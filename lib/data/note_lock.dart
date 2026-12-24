import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';

import 'blobs/document_binaries.dart';
import 'models.dart';
import 'note_content.dart';
import 'store.dart';

/// The key for one locked note, derived from the notes password and the
/// note's own salt.
class NoteKey {
  const NoteKey(this._key, this.salt, this.iterations);

  final SecretKey _key;
  final List<int> salt;
  final int iterations;
}

enum PasswordChange { changed, wrongPassword, mixedPasswords, conflict }

enum DeviceDraftAccess { available, keyMissing, temporarilyUnavailable }

class BackupRestoreCancelled implements Exception {
  const BackupRestoreCancelled();
}

/// The password typed for a locked note in a backup does not open it.
class WrongBackupPassword extends FormatException {
  const WrongBackupPassword() : super('The backup password is wrong.');
}

/// Encrypts locked notes with one notes password, as Notes does.
///
/// A locked note keeps an envelope: AES-256-GCM over the note's document,
/// with a key from PBKDF2-HMAC-SHA256 over the password and a per-note salt.
/// Only the envelope and the title leave the device. After the password is
/// entered once, locked notes stay open until [lockAll] or until the app has
/// been in the background for [autoLockAfter].
class NoteLocker extends ChangeNotifier {
  NoteLocker({
    this.iterations = 310000,
    this.autoLockAfter = const Duration(minutes: 1),
    this.onLock,
    this._now = DateTime.now,
  }) {
    _lifecycle = AppLifecycleListener(onHide: _startAutoLock, onShow: _endAutoLock);
  }

  final DateTime Function() _now;
  DateTime? _hiddenAt;

  void _startAutoLock() {
    _hiddenAt = _now();
    _autoLock?.cancel();
    _autoLock = Timer(autoLockAfter, lockAll);
  }

  /// The timer stops while the system suspends the app, so the clock decides.
  void _endAutoLock() {
    _autoLock?.cancel();
    final away = _now().difference(_hiddenAt ?? _now());
    if (away >= autoLockAfter || away.isNegative) lockAll();
  }

  /// PBKDF2 rounds for new envelopes. Old envelopes keep their own count.
  final int iterations;
  final Duration autoLockAfter;
  final VoidCallback? onLock;

  static final _cipher = AesGcm.with256bits();
  static const _version = 1;
  static const _previousPasswordsKey = 'previousPasswords';
  static const _legacyRevision = 'unversioned';

  late final AppLifecycleListener _lifecycle;
  Timer? _autoLock;
  String? _password;
  Map<String, String> _previousPasswords = const {};
  int _session = 0;
  NotePasswordState? _observedPassword;
  NotePasswordState? _verifiedPassword;
  NotesStore? _observedStore;
  StreamSubscription<NotePasswordState>? _passwordChanges;
  final _keys = <String, NoteKey>{};

  bool get isUnlocked => _password != null;

  /// Starts a session. A new note still requires the current store password.
  void setPassword(String password) => _setPassword(password);

  void _setPassword(
    String password, {
    NotesStore? store,
    NotePasswordState? observed,
    bool verified = false,
    Map<String, String> previousPasswords = const {},
  }) {
    if (_password != password || !mapEquals(_previousPasswords, previousPasswords)) _keys.clear();
    _session++;
    _password = password;
    _previousPasswords = previousPasswords;
    _observedPassword = observed;
    _verifiedPassword = verified ? observed : null;
    if (store != null) _observe(store);
    notifyListeners();
  }

  void _observe(NotesStore store) {
    if (identical(store, _observedStore)) return;
    unawaited(_passwordChanges?.cancel());
    _observedStore = store;
    _passwordChanges = store.watchNotePasswordState().listen((state) async {
      final observed = _observedPassword;
      if (observed == null || samePasswordState(observed, state)) return;
      final session = _session;
      // A delivery queued before local setup or rotation can arrive afterward.
      final current = await store.notePasswordState();
      if (_session == session && !samePasswordState(observed, current)) lockAll();
    });
  }

  /// Checks [password] against this note. A different password can open a
  /// legacy note, but only the current collection password can lock new notes.
  Future<NoteKey?> unlock(
    Map<String, Object?> envelope,
    String password, {
    NotesStore? store,
  }) async {
    final session = _session;
    final observed = await store?.notePasswordState();
    final check = observed?.check;
    final verified = check == null ? null : await _decrypt(check, password);
    final history = _passwordHistory(verified);
    final key = await _findKey(envelope, password, history);
    if (key == null) return null;
    if (store != null && !samePasswordState(observed!, await store.notePasswordState())) {
      return null;
    }
    if (session != _session) return null;
    _setPassword(
      password,
      store: store,
      observed: observed,
      verified: verified != null && observed?.updatedAt != null,
      previousPasswords: history,
    );
    _keys[envelope['salt'] as String] = key;
    return key;
  }

  /// The key for a locked note while the session is open, else null.
  Future<NoteKey?> keyFor(Map<String, Object?> envelope) async {
    final password = _password;
    if (password == null) return null;
    final session = _session;
    final salt = envelope['salt'] as String;
    final key =
        _keys[salt] ??
        (_previousPasswords.isEmpty
            ? await _derive(password, _salt(envelope), envelope['iterations'] as int)
            : await _findKey(envelope, password, _previousPasswords));
    if (session != _session || key == null) return null;
    return _keys[salt] = key;
  }

  /// A key with a fresh salt for a password already held in this session.
  Future<NoteKey> newKey() async {
    final password = _password;
    if (password == null) throw StateError('Notes are locked');
    return _freshKey(password);
  }

  Future<NoteKey> _freshKey(String password) async {
    final salt = SecretKeyData.random(length: 16).bytes;
    return _derive(password, salt, iterations);
  }

  Future<Map<String, Object?>?> passwordCheck(NotesStore store) async =>
      (await store.notePasswordState()).check;

  Future<bool> configurePassword(NotesStore store, String password) async {
    final session = _session;
    const empty = (check: null, updatedAt: null);
    final state = await store.savePasswordCheck(empty, await _newCheck(password));
    if (state == null) return false;
    if (session == _session) _setPassword(password, store: store, observed: state, verified: true);
    return true;
  }

  Future<Map<String, Object?>> _newCheck(
    String password, [
    Map<String, String> previous = const {},
  ]) async =>
      seal({if (previous.isNotEmpty) _previousPasswordsKey: previous}, await _freshKey(password));

  Map<String, String> _passwordHistory(Map<String, Object?>? verified) =>
      Map<String, String>.from((verified?[_previousPasswordsKey] as Map?) ?? const {});

  Future<NoteKey?> _findKey(
    Map<String, Object?> envelope,
    String password,
    Map<String, String> history,
  ) async {
    final revision = envelope[lockRevisionKey];
    final candidates = {
      ?history[revision],
      password,
      if (revision == null || revision == 'unverified-legacy') ...history.values,
    };
    for (final candidate in candidates) {
      final key = await _derive(candidate, _salt(envelope), envelope['iterations'] as int);
      if (await open(envelope, key) != null) return key;
    }
    return null;
  }

  /// Checks the session or supplied password against the current store check.
  /// A successful check of a legacy envelope upgrades it to a synced check.
  Future<bool> validatePassword(NotesStore store, {String? password}) async {
    final session = _session;
    final candidate = password ?? _password;
    if (candidate == null) return false;
    var state = await store.notePasswordState();
    if (session != _session || state.check == null) return false;
    final verified = _verifiedPassword;
    if (candidate == _password && verified != null && samePasswordState(verified, state)) {
      return true;
    }
    final clear = await _decrypt(state.check!, candidate);
    if (clear == null) {
      if (session == _session && candidate == _password) lockAll();
      return false;
    }
    if (session != _session) return false;
    if (state.updatedAt == null) {
      final next = await store.savePasswordCheck(state, await _newCheck(candidate));
      if (next == null) return false;
      state = next;
    }
    if (!samePasswordState(state, await store.notePasswordState()) || session != _session) {
      return false;
    }
    _setPassword(
      candidate,
      store: store,
      observed: state,
      verified: true,
      previousPasswords: _passwordHistory(clear),
    );
    return true;
  }

  /// Locks a previously unlocked note under the current collection password.
  Future<({Note note, NoteKey key})?> lockNote(
    NotesStore store,
    Note expected, {
    Map<String, Object?>? document,
    bool edited = true,
  }) async {
    if (!await validatePassword(store)) return null;
    final session = _session;
    final expectedPassword = _verifiedPassword;
    final password = _password;
    if (password == null || expectedPassword == null) return null;
    final key = await _freshKey(password);
    final clear = document ?? expected.document;
    final envelope = await _sealDocument(store, clear, key);
    if (session != _session) return null;
    final note = await store.saveLocked(
      expected.id,
      envelope,
      readNoteText(clear).title,
      edited: edited,
      expected: expected,
      expectedPassword: expectedPassword,
    );
    return note == null ? null : (note: note, key: key);
  }

  Future<Note?> syncLockedCopy(NotesStore store, Note source) async {
    if (!isLocalSyncCopy(source.id) || !await validatePassword(store)) return null;
    final state = _verifiedPassword!;
    final session = _session;
    var document = source.document;
    if (source.lock case final lock?) {
      final key = await keyFor(lock);
      final clear = key == null ? null : await open(lock, key);
      if (clear == null || session != _session) return null;
      document = clear;
    }
    final sealed = await _sealDocument(store, document, await newKey());
    if (session != _session) return null;
    return store.copyLockedForSync(source, sealed, readNoteText(document).title, state);
  }

  Future<LockRecovery> quarantineDraft(
    NotesStore store,
    Note base,
    Map<String, Object?> document,
    NoteKey? key,
  ) async {
    if (key != null) {
      return store.quarantineDraft(base, {
        ...await _sealDocument(store, document, key),
        lockRevisionKey: ?base.lock?[lockRevisionKey],
      });
    }
    if (await validatePassword(store)) {
      final password = _password;
      final state = _verifiedPassword;
      if (password != null && state != null) {
        return store.quarantineDraft(base, {
          ...await _sealDocument(store, document, await _freshKey(password)),
          lockRevisionKey: ?passwordRevision(state),
        });
      }
    }
    // A remote lock can arrive before this device has ever seen its password.
    final bytes = (await store.deviceDraftKey(create: true))!;
    final sealed = await _sealDocument(store, document, NoteKey(SecretKeyData(bytes), const [], 1));
    return store.quarantineDraft(base, {...sealed, 'kdf': 'device-key', deviceDraftLockKey: true});
  }

  Future<bool> recoverDraft(
    NotesStore store,
    LockRecovery recovery,
    Map<String, Object?> document,
  ) async {
    if (!await validatePassword(store)) return false;
    final password = _verifiedPassword;
    if (password == null) return false;
    return _restoreRecoveryDocument(store, recovery, document, password);
  }

  Future<({Note note, NoteKey key})?> saveEditedNote(
    NotesStore store,
    Note base,
    Map<String, Object?> document,
    NoteKey key,
  ) async {
    NotePasswordState? expectedPassword;
    final revision = base.lock?[lockRevisionKey];
    if (_previousPasswords.containsKey(revision) ||
        ((revision == null || revision == 'unverified-legacy') && _previousPasswords.isNotEmpty)) {
      if (!await validatePassword(store)) return null;
      expectedPassword = _verifiedPassword;
      if (expectedPassword == null) return null;
    }
    final session = _session;
    if (expectedPassword != null) key = await newKey();
    final envelope = await _sealDocument(store, document, key);
    if (session != _session) return null;
    final updated = await store.saveLocked(
      base.id,
      envelope,
      readNoteText(document).title,
      expected: base,
      expectedPassword: expectedPassword,
    );
    return updated == null ? null : (note: updated, key: key);
  }

  Future<bool> recoverLockedNote(
    NotesStore store,
    LockRecovery recovery,
    String? previousPassword, {
    Future<String?> Function()? requestPreviousPassword,
  }) async {
    if (!await validatePassword(store)) return false;
    final password = _verifiedPassword;
    if (password == null) return false;
    final session = _session;
    final lock = recovery.note.lock!;
    Map<String, Object?>? document;
    if (lock[deviceDraftLockKey] == true) {
      document = (await _readDeviceDraft(store, lock)).document;
    } else {
      final current = _password!;
      final key = await _findKey(lock, current, _previousPasswords);
      document = key == null ? null : await open(lock, key);
      if (document == null && session == _session) {
        final candidate = previousPassword ?? await requestPreviousPassword?.call();
        if (candidate != null) document = await _decrypt(lock, candidate);
      }
    }
    if (document == null || session != _session) return false;
    return _restoreRecoveryDocument(store, recovery, document, password);
  }

  Future<DeviceDraftAccess> deviceDraftAccess(NotesStore store, LockRecovery recovery) async =>
      (await _readDeviceDraft(store, recovery.note.lock!)).access;

  Future<({DeviceDraftAccess access, Map<String, Object?>? document})> _readDeviceDraft(
    NotesStore store,
    Map<String, Object?> lock,
  ) async {
    try {
      final bytes = await store.deviceDraftKey();
      if (bytes == null) return (access: DeviceDraftAccess.keyMissing, document: null);
      if (bytes.length != 32) {
        return (access: DeviceDraftAccess.temporarilyUnavailable, document: null);
      }
      final document = await open(lock, NoteKey(SecretKeyData(bytes), const [], 1));
      return (
        access: document == null ? DeviceDraftAccess.keyMissing : DeviceDraftAccess.available,
        document: document,
      );
    } catch (_) {
      return (access: DeviceDraftAccess.temporarilyUnavailable, document: null);
    }
  }

  Future<bool> _restoreRecoveryDocument(
    NotesStore store,
    LockRecovery recovery,
    Map<String, Object?> document,
    NotePasswordState password,
  ) async {
    final session = _session;
    final envelope = await _sealDocument(store, document, await newKey());
    if (session != _session) return false;
    return store.restoreLockedRecovery(
      recovery,
      envelope: envelope,
      title: readNoteText(document).title,
      password: password,
    );
  }

  Future<({List<Note> notes, List<BackupRecovery> recoveries, NotePasswordState password})>
  prepareBackupLocks(
    NotesStore store,
    Iterable<Note> notes, {
    Iterable<BackupRecovery> recoveries = const [],
    Map<String, Object?>? backupCheck,
    Future<bool> Function()? requestCurrentPassword,
    Future<String?> Function(Note note)? requestBackupPassword,
  }) async {
    if (!await validatePassword(store)) {
      if (requestCurrentPassword == null) {
        throw const FormatException('Enter the current Notes password to restore locked notes.');
      }
      if (!await requestCurrentPassword()) throw const BackupRestoreCancelled();
    }
    final state = _verifiedPassword;
    final currentPassword = _password;
    final revision = state == null ? null : passwordRevision(state);
    if (state == null || currentPassword == null || revision == null) {
      throw const FormatException('The Notes password changed. Try restoring again.');
    }
    final session = _session;
    final restored = <Note>[];
    final restoredRecoveries = <BackupRecovery>[];
    var archiveHistory = await _backupHistory(backupCheck, currentPassword);
    var history = {..._previousPasswords, ...?archiveHistory};
    var backupPassword = currentPassword;

    Future<Note> verify(Note note, {required bool recovery}) async {
      if (!note.locked) return note;
      final lock = note.lock!;
      // A known foreign envelope stays quarantined for its original password.
      // Unversioned envelopes still need to try the authenticated history.
      bool foreign() {
        final revision = lock[lockRevisionKey];
        return recovery &&
            archiveHistory != null &&
            revision is String &&
            revision != 'unverified-legacy' &&
            revision != backupCheck?['salt'] &&
            revision != passwordRevision(state) &&
            !history.containsKey(revision);
      }

      var key = await _findKey(lock, backupPassword, history);
      if (key == null && backupPassword != currentPassword) {
        key = await _findKey(lock, currentPassword, _previousPasswords);
      }
      if (key == null) {
        if (foreign()) return note;
        if (requestBackupPassword == null) {
          throw const FormatException('Enter the backup password to restore locked notes.');
        }
        final candidate = await requestBackupPassword(note);
        if (candidate == null) throw const BackupRestoreCancelled();
        final authenticated = await _backupHistory(backupCheck, candidate);
        if (authenticated != null) {
          archiveHistory = authenticated;
          history = {..._previousPasswords, ...authenticated};
          backupPassword = candidate;
        }
        key = await _findKey(lock, candidate, history);
        if (key == null && foreign()) return note;
        if (key == null) throw const WrongBackupPassword();
        backupPassword = candidate;
      }
      final document = (await open(lock, key))!;
      final title = readNoteText(document).title;
      final envelope = await _sealDocument(store, document, await _freshKey(currentPassword));
      return note.copyWith(
        lock: () => {...envelope, lockRevisionKey: revision},
        document: noteDocumentFromLines([title]),
        title: title,
        preview: '',
        plainText: title,
        tags: const [],
      );
    }

    for (final note in notes) {
      restored.add(await verify(note, recovery: false));
    }
    for (final (:key, :note) in recoveries) {
      restoredRecoveries.add((key: key, note: await verify(note, recovery: true)));
    }
    // Auto-lock ran while the password prompt was open.
    if (session != _session) throw const BackupRestoreCancelled();
    return (notes: restored, recoveries: restoredRecoveries, password: state);
  }

  Future<Map<String, String>?> _backupHistory(Map<String, Object?>? check, String password) async {
    if (check == null) return null;
    try {
      final clear = await _decrypt(check, password);
      return clear == null ? null : _passwordHistory(clear);
    } on Object {
      throw const FormatException('This backup has a damaged Note Lock password check.');
    }
  }

  Future<Map<String, Object?>?> _decrypt(Map<String, Object?> envelope, String password) async =>
      open(envelope, await _derive(password, _salt(envelope), envelope['iterations'] as int));

  /// Re-seals the entire locked collection, including Recently Deleted.
  Future<PasswordChange> changePassword(
    NotesStore store,
    String oldPassword,
    String newPassword,
  ) async {
    final session = _session;
    final snapshot = await store.lockSnapshot();
    final check = snapshot.password.check;
    final clear = check == null ? null : await _decrypt(check, oldPassword);
    if (clear == null) {
      return PasswordChange.wrongPassword;
    }
    final previous = _passwordHistory(clear);
    final envelopes = <String, Map<String, Object?>>{};
    for (final note in snapshot.notes) {
      final key = await _findKey(note.lock!, oldPassword, previous);
      final document = key == null ? null : await open(note.lock!, key);
      if (document == null) return PasswordChange.mixedPasswords;
      envelopes[note.id] = await _sealDocument(store, document, await _freshKey(newPassword));
    }
    previous[passwordRevision(snapshot.password) ?? _legacyRevision] = oldPassword;
    final state = await store.replaceLocks(
      expectedPassword: snapshot.password,
      expectedNotes: snapshot.notes,
      envelopes: envelopes,
      passwordCheck: await _newCheck(newPassword, previous),
      previousRevisions: previous.keys,
    );
    if (state == null) return PasswordChange.conflict;
    if (session == _session) {
      _setPassword(
        newPassword,
        store: store,
        observed: state,
        verified: true,
        previousPasswords: previous,
      );
    }
    return PasswordChange.changed;
  }

  /// Closes the session: locked notes need the password again.
  void lockAll() {
    _autoLock?.cancel();
    _session++;
    if (_password == null) return;
    _password = null;
    _previousPasswords = const {};
    _observedPassword = null;
    _verifiedPassword = null;
    _keys.clear();
    onLock?.call();
    notifyListeners();
  }

  Future<Map<String, Object?>> _sealDocument(
    NotesStore store,
    Map<String, Object?> document,
    NoteKey key,
  ) async => seal(await inlineNoteBlobs(document, store.binaries), key);

  /// Encrypts [document] into an envelope for storage and sync.
  Future<Map<String, Object?>> seal(Map<String, Object?> document, NoteKey key) async {
    final box = await _cipher.encrypt(utf8.encode(jsonEncode(document)), secretKey: key._key);
    return {
      'v': _version,
      'kdf': 'pbkdf2-sha256',
      'iterations': key.iterations,
      'salt': base64Encode(key.salt),
      'nonce': base64Encode(box.nonce),
      'data': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };
  }

  /// Decrypts an envelope, or returns null when the key does not fit.
  Future<Map<String, Object?>?> open(Map<String, Object?> envelope, NoteKey key) async {
    try {
      final clear = await _cipher.decrypt(
        SecretBox(
          base64Decode(envelope['data'] as String),
          nonce: base64Decode(envelope['nonce'] as String),
          mac: Mac(base64Decode(envelope['mac'] as String)),
        ),
        secretKey: key._key,
      );
      return (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
    } on SecretBoxAuthenticationError {
      return null;
    }
  }

  static List<int> _salt(Map<String, Object?> envelope) => base64Decode(envelope['salt'] as String);

  static Future<NoteKey> _derive(String password, List<int> salt, int iterations) async {
    final kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256);
    final key = await kdf.deriveKeyFromPassword(password: password, nonce: salt);
    return NoteKey(key, salt, iterations);
  }

  @override
  void dispose() {
    _autoLock?.cancel();
    _session++;
    _password = null;
    _previousPasswords = const {};
    _keys.clear();
    unawaited(_passwordChanges?.cancel());
    _lifecycle.dispose();
    super.dispose();
  }
}
