import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/widgets.dart';

import 'store.dart';

/// The key for one locked note, derived from the notes password and the
/// note's own salt.
class NoteKey {
  const NoteKey(this._key, this.salt, this.iterations);

  final SecretKey _key;
  final List<int> salt;
  final int iterations;
}

/// Encrypts locked notes with one notes password, as Notes does.
///
/// A locked note keeps an envelope: AES-256-GCM over the note's document,
/// with a key from PBKDF2-HMAC-SHA256 over the password and a per-note salt.
/// Only the envelope and the title leave the device. After the password is
/// entered once, locked notes stay open until [lockAll] or until the app has
/// been in the background for [autoLockAfter].
class NoteLocker extends ChangeNotifier {
  NoteLocker({this.iterations = 310000, this.autoLockAfter = const Duration(minutes: 1)}) {
    _lifecycle = AppLifecycleListener(
      onPause: () => _autoLock = Timer(autoLockAfter, lockAll),
      onResume: () => _autoLock?.cancel(),
    );
  }

  /// PBKDF2 rounds for new envelopes. Old envelopes keep their own count.
  final int iterations;
  final Duration autoLockAfter;

  static final _cipher = AesGcm.with256bits();
  static const _version = 1;

  late final AppLifecycleListener _lifecycle;
  Timer? _autoLock;
  String? _password;
  final _keys = <String, NoteKey>{};

  bool get isUnlocked => _password != null;

  /// Starts a session with a new password: when no note is locked yet, or after
  /// every locked note was re-sealed.
  void setPassword(String password) {
    _password = password;
    _keys.clear();
    notifyListeners();
  }

  /// Checks [password] against a locked note. On success the session starts
  /// and the note's key is returned; a wrong password gives null.
  Future<NoteKey?> unlock(Map<String, Object?> envelope, String password) async {
    final key = await _derive(password, _salt(envelope), envelope['iterations'] as int);
    if (await open(envelope, key) == null) return null;
    _password = password;
    _keys[envelope['salt'] as String] = key;
    notifyListeners();
    return key;
  }

  /// The key for a locked note while the session is open, else null.
  Future<NoteKey?> keyFor(Map<String, Object?> envelope) async {
    final password = _password;
    if (password == null) return null;
    final salt = envelope['salt'] as String;
    return _keys[salt] ??= await _derive(password, _salt(envelope), envelope['iterations'] as int);
  }

  /// A key with a fresh salt, for a note being locked now.
  Future<NoteKey> newKey() async {
    final password = _password;
    if (password == null) throw StateError('Notes are locked');
    final key = await _freshKey(password);
    _keys[base64Encode(key.salt)] = key;
    return key;
  }

  Future<NoteKey> _freshKey(String password) async {
    final salt = SecretKeyData.random(length: 16).bytes;
    final key = await _derive(password, salt, iterations);
    return key;
  }

  /// Synced envelopes take precedence over a local setup from another session.
  Future<Map<String, Object?>?> passwordCheck(NotesStore store) async {
    final note = await store.anyLockedNote();
    return note?.lock ?? (await store.readMeta<Map>(notePasswordCheckKey))?.cast<String, Object?>();
  }

  Future<void> configurePassword(NotesStore store, String password) async {
    final check = await seal(const {}, await _freshKey(password));
    await store.writeMeta(notePasswordCheckKey, check);
    setPassword(password);
  }

  /// Re-seals every locked note under [newPassword] with fresh keys, all or
  /// nothing. Returns false, changing nothing, when [oldPassword] does not open
  /// them. The session continues with the new password.
  Future<bool> changePassword(NotesStore store, String oldPassword, String newPassword) async {
    final notes = await store.lockedNotes();
    final check = notes.firstOrNull?.lock ?? await passwordCheck(store);
    if (check == null) return false;
    Future<Map<String, Object?>?> decrypt(Map<String, Object?> envelope) async =>
        open(envelope, await _derive(oldPassword, _salt(envelope), envelope['iterations'] as int));
    if (notes.isEmpty && await decrypt(check) == null) return false;
    final envelopes = <String, Map<String, Object?>>{};
    for (final note in notes) {
      final document = await decrypt(note.lock!);
      if (document == null) return false;
      envelopes[note.id] = await seal(document, await _freshKey(newPassword));
    }
    final nextCheck = await seal(const {}, await _freshKey(newPassword));
    await store.replaceLocks(envelopes, passwordCheck: nextCheck);
    setPassword(newPassword);
    return true;
  }

  /// Closes the session: locked notes need the password again.
  void lockAll() {
    _autoLock?.cancel();
    if (_password == null) return;
    _password = null;
    _keys.clear();
    notifyListeners();
  }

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
    _lifecycle.dispose();
    super.dispose();
  }
}
