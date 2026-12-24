import 'dart:async';
import 'dart:convert' show base64Decode, base64Encode, jsonEncode;
import 'dart:io' show Platform;
import 'dart:math' show max;

import 'package:cryptography/cryptography.dart' show SecretKeyData;
import 'package:flutter/foundation.dart' show kIsWeb, listEquals, mapEquals;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sembast/sembast.dart';
// Sembast exposes committed record generations through its store implementation.
// ignore: implementation_imports
import 'package:sembast/src/database_client_impl.dart' show getClient;
import 'package:uuid/uuid.dart';

import 'blobs/binary_resolver.dart';
import 'blobs/blob_store.dart';
import 'blobs/document_binaries.dart';
import 'folder_tree.dart';
import 'models.dart';
import 'note_content.dart';
import 'preferences.dart' show defaultMathResultsKey, defaultNoteFontKey;
import 'storage_health.dart';
import 'sync_record.dart';

/// Every device creates the default folder with this id, so sync never
/// duplicates it.
const defaultFolderId = 'notes';
const _welcomeKey = 'device.welcome';
const notePasswordCheckKey = 'lock.passwordCheck';
const trashRetention = Duration(days: 30);

typedef NoteCounts = ({
  int total,
  int pinned,
  int trash,
  Map<String, int> byFolder,
  List<String> tags,
});

typedef BlobMigrationRewrite = ({String key, Note expected, Map<String, Object?> document});

typedef FolderOverview = ({List<Folder> folders, NoteCounts counts});

typedef SyncAcknowledgment = ({
  SyncKey key,
  int updatedAt,
  String? acceptedRevision,
  Map? acceptedLock,
});

typedef NotePasswordState = ({Map<String, Object?>? check, int? updatedAt});

String? passwordRevision(NotePasswordState password) =>
    password.updatedAt == null ? null : password.check?['salt'] as String?;

const lockRevisionKey = 'passwordRevision';
const _rotationBaseKey = 'rotationBase';
const deviceDraftLockKey = 'deviceDraft';
const _deviceDraftKey = 'lock.recoveryDraftKey';
const _draftKeyCompaction = 'migration.compactDraftKey';
const _noteTextMigrationKey = 'migration.noteText.v1';
const _noteTextMigrationBatch = 64;
const _previousRevisionsKey = 'previousRevisions';
const _localSyncCopyPrefix = 'local-';

bool isLocalSyncCopy(String id) => id.startsWith(_localSyncCopyPrefix);

typedef BackupRecovery = ({String key, Note note});

typedef LockRecovery = ({String key, Note note, bool fromSync});

typedef BackupRows = ({
  List<Map<String, Object?>> folders,
  List<Map<String, Object?>> notes,
  Map<String, Map<String, Object?>> recoveries,
  Map<String, Object?> settings,
  Map<String, Object?>? passwordCheck,
});

bool samePasswordState(NotePasswordState a, NotePasswordState b) =>
    a.updatedAt == b.updatedAt &&
    (a.updatedAt == null ? sameNoteLockKey(a.check, b.check) : mapEquals(a.check, b.check));

bool sameEditBase(Note a, Note b) =>
    a.id == b.id &&
    a.updatedAt == b.updatedAt &&
    a.visible == b.visible &&
    a.readOnly == b.readOnly &&
    mapEquals(a.lock, b.lock);

typedef Clock = int Function();
int systemClock() => DateTime.now().millisecondsSinceEpoch;

/// Local, offline-first storage for folders and notes. Every local change is
/// recorded as pending until the sync engine confirms it.
class NotesStore {
  NotesStore._(this._db, this._now, this._draftStorage, this.binaries);

  static Future<NotesStore> open(
    Database db, {
    Clock now = systemClock,
    FlutterSecureStorage draftStorage = _defaultDraftStorage,
    BinaryResolver binaries = const BinaryResolver(),
  }) async {
    final store = NotesStore._(db, now, draftStorage, binaries);
    await store._ensureDefaultFolder();
    await store._scrubLegacyLockedRows();
    if (await store.readMeta<List>(_deviceDraftKey) != null) await store.deviceDraftKey();
    if (await store.readMeta<bool>(_draftKeyCompaction) == true) {
      if (await store._compact()) await store.deleteMeta(_draftKeyCompaction);
    }
    // The append-only file is native. Older web tabs share the IndexedDB schema.
    if (!kIsWeb) await store._migrateNoteText();
    return store;
  }

  final BinaryResolver binaries;
  final Database _db;
  final Clock _now;
  final _folders = stringMapStoreFactory.store('folders');
  final _notes = stringMapStoreFactory.store('notes');
  final _pending = StoreRef<String, int>('pending');
  final _lockRecoveries = stringMapStoreFactory.store('lockRecoveries');
  final _syncedNoteMacs = StoreRef<String, String>('syncedNoteMacs');
  final _unlockBases = StoreRef<String, String>('syncUnlockBases');

  /// Lock changes sent to the server whose reply has not arrived. See [recordLockUploads].
  final _lockUploads = StoreRef<String, List<Object?>>('syncLockUploads');

  /// The newest version at which a server held each note locked, as far as this device knows.
  final _serverLockVersions = StoreRef<String, int>('syncServerLockVersions');
  final _meta = StoreRef<String, Object?>('meta');
  final _uuid = const Uuid();
  final _blobJobs = BlobJobQueue();
  final _closeCallbacks = <Future<void> Function()>[];
  Future<void>? _closing;
  _NoteSummaryIndex? _summaries;

  /// Registers cleanup for a service scoped to this store.
  void addCloseCallback(Future<void> Function() callback) {
    if (_closing != null) throw StateError('The notes store is closing.');
    _closeCallbacks.add(callback);
  }

  /// Tears down store services before closing the database.
  Future<void> close() => _closing ??= Future<void>.microtask(_close);

  Future<void> _close() async {
    try {
      final cleanups = [for (final callback in _closeCallbacks) Future<void>.sync(callback)];
      _closeCallbacks.clear();
      await Future.wait(cleanups);
    } finally {
      try {
        await _summaries?.close();
      } finally {
        await _db.close();
      }
    }
  }

  Future<T> runBlobJob<T>(Future<T> Function() job) => _blobJobs.run(job);

  // Folders

  Finder _folderFinder({required bool includeTrash}) => Finder(
    filter: Filter.and([
      Filter.notEquals('removed', true),
      if (!includeTrash) Filter.isNull('deletedAt'),
    ]),
  );

  List<Folder> _folderSnapshots(List<RecordSnapshot<String, Map<String, Object?>>> rows) =>
      _sortFolders(rows.map((r) => Folder.fromJson(r.value)));

  Stream<List<Folder>> watchFolders({bool includeTrash = false}) => _folders
      .query(finder: _folderFinder(includeTrash: includeTrash))
      .onSnapshots(_db)
      .map(_folderSnapshots);

  Future<FolderOverview> readFolderOverview() async {
    final (folders, counts) = await (
      _folders.find(_db, finder: _folderFinder(includeTrash: true)),
      watchNoteCounts().first,
    ).wait;
    return (folders: _folderSnapshots(folders), counts: counts);
  }

  Future<List<Folder>> folders() async => _sortFolders(
    (await _folders.find(_db)).map((r) => Folder.fromJson(r.value)).where((f) => f.visible),
  );

  Future<Folder?> folder(String id) async {
    final json = await _folders.record(id).get(_db);
    return json == null ? null : Folder.fromJson(json);
  }

  Future<Folder> createFolder(
    String name, {
    String? parentId,
    FolderAppearance appearance = const FolderAppearance(),
  }) => _db.transaction((txn) async {
    if (parentId != null) {
      final parent = await _folders.record(parentId).get(txn);
      if (parent == null || !Folder.fromJson(parent).visible) {
        throw StateError('The parent folder is no longer available.');
      }
    }
    final now = _now();
    final folder = Folder(
      id: _uuid.v4(),
      name: name.trim(),
      createdAt: now,
      updatedAt: now,
      parentId: parentId,
      appearance: appearance,
    );
    await _putFolder(folder, txn);
    return folder;
  });

  Future<void> renameFolder(String id, String name) async {
    await updateFolder(id, name: name);
  }

  Future<bool> updateFolder(String id, {required String name, FolderAppearance? appearance}) =>
      _db.transaction((txn) async {
        final json = await _folders.record(id).get(txn);
        if (json == null || !Folder.fromJson(json).visible) return false;
        final folder = Folder.fromJson(json);
        await _putFolder(
          folder.copyWith(
            name: name.trim(),
            appearance: appearance,
            updatedAt: _nextVersion(_now(), folder.updatedAt),
          ),
          txn,
        );
        return true;
      });

  /// Moves a folder intact, or returns false if the destination is invalid.
  Future<bool> moveFolder(String id, String? parentId) => _db.transaction((txn) async {
    if (id == defaultFolderId) return false;
    final tree = await _readFolderTree(txn);
    if (!tree.canMove(id, parentId)) return false;
    final folder = tree[id]!;
    if (folder.parentId != parentId) {
      await _putFolder(
        folder.copyWith(
          parentId: () => parentId,
          updatedAt: _nextVersion(_now(), folder.updatedAt),
        ),
        txn,
      );
    }
    return true;
  });

  Future<void> removeFolder(String id) => _db.transaction((txn) async {
    if (id == defaultFolderId) return;
    final tree = await _readFolderTree(txn);
    final now = _now();
    final folders = await _trashBranch(tree, id, id, now, txn);
    if (folders.isEmpty) return;
    final rows = await _notes.find(
      txn,
      finder: Finder(
        filter: Filter.and([
          Filter.inList('folderId', folders.keys.toList()),
          Filter.isNull('deletedAt'),
          Filter.notEquals('purged', true),
        ]),
      ),
    );
    for (final row in rows) {
      await _trashWithFolder(Note.fromStoredJson(row.value), id, now, txn);
    }
  });

  Future<Map<String, Folder>> _trashBranch(
    FolderTree tree,
    String id,
    String root,
    int deletedAt,
    DatabaseClient txn,
  ) async {
    final changed = <String, Folder>{};
    for (final folderId in tree.subtreeIds(id)) {
      if (folderId == defaultFolderId) continue;
      final folder = tree[folderId]!;
      final deleted = folder.copyWith(
        deletedAt: () => deletedAt,
        trashRootId: () => root,
        updatedAt: _nextVersion(deletedAt, folder.updatedAt),
      );
      await _putFolder(deleted, txn);
      changed[folder.id] = deleted;
    }
    return changed;
  }

  Future<void> _trashWithFolder(Note note, String root, int deletedAt, DatabaseClient txn) =>
      _putNote(
        note.copyWith(
          deletedAt: () => max(deletedAt, note.editedAt),
          trashRootId: () => root,
          updatedAt: _nextVersion(deletedAt, note.updatedAt),
        ),
        txn,
      );

  Future<void> restoreFolder(String id) => _db.transaction((txn) async {
    final json = await _folders.record(id).get(txn);
    if (json == null) return;
    final root = Folder.fromJson(json);
    if (!root.inTrash || root.trashRootId != id) return;
    final parent = root.parentId == null ? null : await _folders.record(root.parentId!).get(txn);
    final keepParent = parent != null && Folder.fromJson(parent).visible;
    await _recoverGroup(
      txn,
      Finder(filter: Filter.equals('trashRootId', id)),
      detachRoot: keepParent ? null : id,
    );
  });

  Future<void> _recoverGroup(DatabaseClient txn, Finder match, {String? detachRoot}) async {
    final now = _now();
    for (final row in await _folders.find(txn, finder: match)) {
      final folder = Folder.fromJson(row.value);
      if (!folder.inTrash) continue;
      await _putFolder(
        folder.copyWith(
          parentId: folder.id == detachRoot ? () => null : null,
          deletedAt: () => null,
          trashRootId: () => null,
          updatedAt: _nextVersion(now, folder.updatedAt),
        ),
        txn,
      );
    }
    for (final row in await _notes.find(txn, finder: match)) {
      final note = Note.fromStoredJson(row.value);
      if (note.inTrash) await _restoreNote(note, txn);
    }
  }

  Future<void> purgeFolder(String id) => _db.transaction((txn) async {
    final json = await _folders.record(id).get(txn);
    if (json == null || !Folder.fromJson(json).inTrash) return;
    await _purgeTrash(txn, Filter.equals('trashRootId', id));
  });

  Future<FolderTree> _readFolderTree(DatabaseClient txn) async {
    final rows = await _folders.find(txn);
    return FolderTree(rows.map((row) => Folder.fromJson(row.value)));
  }

  // Notes

  Stream<List<Note>> watchNotes({
    String? folderId,
    bool trash = false,
    String? trashRootId,
    String? tag,
    bool pinned = false,
  }) => _notes
      .query(
        finder: Finder(
          filter: Filter.and([
            Filter.notEquals('purged', true),
            if (trash) Filter.notNull('deletedAt') else Filter.isNull('deletedAt'),
            if (folderId != null) Filter.equals('folderId', folderId),
            if (trashRootId != null) Filter.equals('trashRootId', trashRootId),
            if (pinned) Filter.equals('pinned', true),
            if (tag != null) Filter.arrayContains('tags', tag),
          ]),
        ),
      )
      .onSnapshots(_db)
      .map((rows) => rows.map((row) => Note.fromStoredJson(row.value)).toList());

  Stream<List<NoteSummary>> get _summarySnapshots => Stream.multi((controller) {
    final index = _summaries ??= _NoteSummaryIndex(_notes, _db);
    index.listen(controller);
  });

  Stream<List<NoteSummary>> watchNoteSummaries({
    String? folderId,
    bool trash = false,
    String? trashRootId,
    String? tag,
    bool pinned = false,
  }) => _summarySnapshots
      .map(
        (notes) => [
          for (final note in notes)
            if ((note.deletedAt != null) == trash &&
                (folderId == null || note.folderId == folderId) &&
                (trashRootId == null || note.trashRootId == trashRootId) &&
                (!pinned || note.pinned) &&
                (tag == null || note.tags.contains(tag)))
              note,
        ],
      )
      .distinct(listEquals);

  /// Reads the full record only when the list opens a long-press preview.
  Note? noteForListPreview(String id) => _summaries?.readNote(id);

  NoteCounts _countNotes(List<NoteSummary> notes) {
    var total = 0;
    var pinned = 0;
    var trash = 0;
    final byFolder = <String, int>{};
    final tags = <String>{};
    for (final note in notes) {
      if (note.deletedAt != null) {
        trash++;
        continue;
      }
      total++;
      if (note.pinned) pinned++;
      byFolder.update(note.folderId, (count) => count + 1, ifAbsent: () => 1);
      tags.addAll(note.tags);
    }
    return (
      total: total,
      pinned: pinned,
      trash: trash,
      byFolder: byFolder,
      tags: tags.toList()..sort(),
    );
  }

  /// Keeps the Folders screen independent of note documents and body edits.
  Stream<NoteCounts> watchNoteCounts() => _summarySnapshots
      .map(_countNotes)
      .distinct(
        (before, after) =>
            before.total == after.total &&
            before.pinned == after.pinned &&
            before.trash == after.trash &&
            mapEquals(before.byFolder, after.byFolder) &&
            listEquals(before.tags, after.tags),
      );

  Stream<List<String>> watchTags() =>
      watchNoteCounts().map((counts) => counts.tags).distinct(listEquals);

  Stream<Note?> watchNote(String id) =>
      _notes.record(id).onSnapshot(_db).map((r) => r == null ? null : Note.fromStoredJson(r.value));

  Future<Note?> note(String id) async {
    final json = await _notes.record(id).get(_db);
    return json == null ? null : Note.fromStoredJson(json);
  }

  /// A fresh note id, for opening a note page before [createNote] finishes.
  String newNoteId() => _uuid.v4();

  Future<Note> createNote({
    String folderId = defaultFolderId,
    Map<String, Object?>? document,
    String? id,
  }) =>
      _db.transaction((txn) => _createNote(txn, folderId, document ?? emptyNoteDocument(), id: id));

  Future<Note> _createNote(
    Transaction txn,
    String folderId,
    Map<String, Object?> document, {
    String? id,
  }) async {
    final now = _now();
    final text = readNoteText(document);
    final math = await _meta.record(defaultMathResultsKey).get(txn);
    final font = await _meta.record(defaultNoteFontKey).get(txn);
    final note = Note(
      id: id ?? _uuid.v4(),
      folderId: await _liveDestination(folderId, txn),
      document: document,
      title: text.title,
      preview: text.preview,
      plainText: text.plainText,
      tags: text.tags,
      createdAt: now,
      updatedAt: now,
      editedAt: now,
      font: NoteFont.values.asNameMap()[font] ?? NoteFont.inter,
      mathResults: MathResults.values.asNameMap()[math] ?? MathResults.suggest,
    );
    await _putNote(note, txn);
    return note;
  }

  Future<bool> welcomeNeeded() async => await readMeta<String>(_welcomeKey) != 'complete';

  /// Seeds the welcome note and records its creation together, so quitting
  /// during onboarding can show the page again without creating another note.
  Future<bool> prepareWelcome(Map<String, Object?> document) => _db.transaction((txn) async {
    switch (await _meta.record(_welcomeKey).get(txn)) {
      case 'complete':
        return false;
      case 'pending':
        return true;
    }
    if ((await _notes.findKeys(txn, finder: Finder(limit: 1))).isNotEmpty) {
      await _meta.record(_welcomeKey).put(txn, 'complete');
      return false;
    }
    await _createNote(txn, defaultFolderId, document);
    await _meta.record(_welcomeKey).put(txn, 'pending');
    return true;
  });

  Future<void> completeWelcome() => writeMeta(_welcomeKey, 'complete');

  /// Copies a note into its folder under the same title, as Notes does.
  Future<Note?> duplicateNote(String id) async {
    final source = await note(id);
    if (source == null || !source.visible) return null;
    final now = _now();
    final copy = source.copyWith(updatedAt: now, editedAt: now, pinned: false);
    final created = Note(
      id: _newCopyId(source),
      folderId: copy.folderId,
      document: copy.document,
      title: copy.title,
      preview: copy.preview,
      plainText: copy.plainText,
      tags: copy.tags,
      createdAt: now,
      updatedAt: now,
      editedAt: now,
      lock: copy.lock,
      readOnly: copy.readOnly,
      textSize: copy.textSize,
      font: copy.font,
      attachmentView: copy.attachmentView,
      mathResults: copy.mathResults,
      pageBackground: copy.pageBackground,
    );
    await _db.transaction((txn) => _putNote(created, txn));
    return created;
  }

  Future<Note?> updateDocument(
    String id,
    Map<String, Object?> document, {
    Note? expected,
    EditorNoteTextCache? editorCache,
  }) => _update(
    id,
    (note) => _withDocument(note, document, editorCache: editorCache),
    edited: true,
    where: (note) =>
        note.visible &&
        !note.locked &&
        !note.readOnly &&
        (expected == null || sameEditBase(expected, note)),
  );

  /// Drops the placeholder only if it is still the empty note the editor opened.
  Future<Note?> discardEmptyNote(Note expected) => _update(
    expected.id,
    _purgedNote,
    where: (note) =>
        note.visible &&
        !note.locked &&
        !note.readOnly &&
        sameEditBase(expected, note) &&
        note.pageBackground == PageBackground.none &&
        !hasNoteContent(note.document),
  );

  /// Appends an external edit against the latest record, including its current permissions.
  Future<Note?> editWritableDocument(
    String id,
    Map<String, Object?> Function(Map<String, Object?>) edit,
  ) => _update(id, (note) {
    if (!note.visible || note.locked || note.readOnly) return null;
    return _withDocument(note, edit(note.document));
  }, edited: true);

  Note _withDocument(Note note, Map<String, Object?> document, {EditorNoteTextCache? editorCache}) {
    final text = readNoteText(document, editorCache: editorCache);
    return note.copyWith(
      document: document,
      title: text.title,
      preview: text.preview,
      plainText: text.plainText,
      tags: text.tags,
    );
  }

  Future<Note?> saveRecoveredDraft(Note base, Map<String, Object?> document) =>
      _db.transaction((txn) async {
        final current = await _notes.record(base.id).get(txn);
        if (base.locked || current?['lock'] != null) return null;
        final recovered = _withDocument(await _newCopy(txn, base), document);
        await _putNote(recovered, txn);
        return recovered;
      });

  String _newCopyId(Note base, {bool localOnly = false}) =>
      '${localOnly || isLocalSyncCopy(base.id) ? _localSyncCopyPrefix : ''}${_uuid.v4()}';

  Future<Note> _newCopy(
    DatabaseClient txn,
    Note base, {
    String? folderId,
    bool localOnly = false,
    String? id,
  }) async {
    final now = _now();
    return base.copyWith(
      id: id ?? _newCopyId(base, localOnly: localOnly),
      folderId: folderId ?? await _liveDestination(base.folderId, txn),
      createdAt: now,
      updatedAt: now,
      editedAt: now,
      pinned: false,
      deletedAt: () => null,
      trashRootId: () => null,
      purged: false,
      readOnly: false,
    );
  }

  Note _sealedNote(Note note, Map<String, Object?> envelope, String title) => note.copyWith(
    lock: () => envelope,
    document: noteDocumentFromLines([title]),
    title: title,
    preview: '',
    plainText: title,
    tags: const [],
  );

  /// Stores a locked note: the envelope, and the title in the clear so lists
  /// and search can show it.
  ///
  /// Locking from a list is not an edit: pass `edited: false` to keep Date Edited.
  Future<Note?> saveLocked(
    String id,
    Map<String, Object?> lock,
    String title, {
    bool edited = true,
    Note? expected,
    Map<String, Object?>? expectedLock,
    NotePasswordState? expectedPassword,
  }) => _update(
    id,
    edited: edited,
    expectedPassword: expectedPassword,
    expectedLockRevision: expectedPassword == null
        ? ((expected?.lock ?? expectedLock)?[lockRevisionKey] as String?)
        : null,
    where: (note) {
      if (!note.visible || (edited && note.readOnly)) return false;
      if (expectedLock != null && !mapEquals(expectedLock, note.lock)) return false;
      return expected == null || sameEditBase(expected, note);
    },
    (note) => _sealedNote(note, {
      ...lock,
      if ((expectedPassword == null
              ? (note.lock?[lockRevisionKey])
              : passwordRevision(expectedPassword))
          case final String revision)
        lockRevisionKey: revision,
      if ((note.lock != null &&
                  expectedPassword != null &&
                  note.lock?[lockRevisionKey] != passwordRevision(expectedPassword)
              ? (note.lock?['mac'])
              : (note.lock?[_rotationBaseKey]))
          case final String base)
        _rotationBaseKey: base,
    }, title),
  );

  Future<Note?> copyLockedForSync(
    Note expected,
    Map<String, Object?> envelope,
    String title,
    NotePasswordState password,
  ) => _db.transaction((txn) async {
    final current = await _notes.record(expected.id).get(txn);
    if (current == null || !isLocalSyncCopy(expected.id)) return null;
    final source = Note.fromStoredJson(current);
    if (!source.visible ||
        !sameEditBase(expected, source) ||
        !samePasswordState(password, await _passwordState(txn))) {
      return null;
    }
    final copy = await _newCopy(txn, source, id: _uuid.v4());
    final sealed = _sealedNote(copy, {
      ...envelope,
      lockRevisionKey: passwordRevision(password)!,
    }, title);
    await _putNote(sealed, txn);
    return sealed;
  });

  /// Removes the lock and stores [document] in the clear again.
  Future<Note?> removeLock(
    String id,
    Map<String, Object?> document, {
    bool edited = true,
    Note? expected,
    InlineBlobCache? blobCache,
  }) => _update(
    id,
    edited: edited,
    removingLock: true,
    where: (note) =>
        note.visible && note.locked && (expected == null || sameEditBase(expected, note)),
    (note) async {
      final clear = await extractNoteBlobs(document, binaries, cache: blobCache);
      return _withDocument(note, clear).copyWith(lock: () => null);
    },
  );

  Finder _lockedFinder({int? limit}) => Finder(
    limit: limit,
    filter: Filter.and([Filter.notNull('lock'), Filter.notEquals('purged', true)]),
    sortOrders: [SortOrder('updatedAt', false), SortOrder(Field.key)],
  );

  Future<List<Note>> lockedNotes() => _lockedNotes(_db);

  Future<List<Note>> _lockedNotes(DatabaseClient client) async => (await _notes.find(
    client,
    finder: _lockedFinder(),
  )).map((r) => Note.fromJson(r.value)).toList();

  Future<Note?> anyLockedNote() async {
    final latest = await _notes.findFirst(_db, finder: _lockedFinder());
    return latest == null ? null : Note.fromJson(latest.value);
  }

  Future<NotePasswordState> notePasswordState() => _passwordState(_db);

  Future<NotePasswordState> _passwordState(DatabaseClient client) async {
    final data = (await _meta.record(notePasswordCheckKey).get(client) as Map?)
        ?.cast<String, Object?>();
    if (data?['updatedAt'] case final int version) {
      return (check: (data!['check'] as Map).cast<String, Object?>(), updatedAt: version);
    }
    // Legacy devices stored setup locally and synced only the note envelopes.
    final latest = await _notes.findFirst(client, finder: _lockedFinder());
    return (
      check: (latest?.value['lock'] as Map?)?.cast<String, Object?>() ?? data,
      updatedAt: null,
    );
  }

  Stream<NotePasswordState> watchNotePasswordState() => Stream<void>.multi((events) {
    final meta = watchMeta<Object?>(notePasswordCheckKey).listen((_) => events.add(null));
    final legacy = _notes
        .query(finder: _lockedFinder(limit: 1))
        .onSnapshots(_db)
        .listen((_) => events.add(null));
    events.onCancel = () async {
      await meta.cancel();
      await legacy.cancel();
    };
  }).asyncMap((_) => notePasswordState()).distinct(samePasswordState);

  Future<({NotePasswordState password, List<Note> notes})> lockSnapshot() =>
      _db.transaction((txn) async {
        final password = await _passwordState(txn);
        return (password: password, notes: await _rotationNotes(txn, password));
      });

  Future<List<Note>> _rotationNotes(DatabaseClient client, NotePasswordState password) async {
    final revision = passwordRevision(password);
    final previous = await _previousRevisions(client);
    return (await _lockedNotes(client))
        .where(
          (note) =>
              note.lock?[lockRevisionKey] == null ||
              note.lock?[lockRevisionKey] == revision ||
              previous.contains(note.lock?[lockRevisionKey]),
        )
        .toList();
  }

  /// Sets the check after setup or after verifying a legacy password.
  Future<NotePasswordState?> savePasswordCheck(
    NotePasswordState expected,
    Map<String, Object?> check,
  ) => _db.transaction((txn) async {
    if (!samePasswordState(expected, await _passwordState(txn))) return null;
    return _putPasswordCheck(txn, check, expected);
  });

  Future<NotePasswordState> _putPasswordCheck(
    DatabaseClient txn,
    Map<String, Object?> check,
    NotePasswordState previous, {
    Iterable<String> previousRevisions = const [],
  }) async {
    final version = _nextVersion(_now(), previous.updatedAt ?? 0);
    final pending = await _pending.record(notePasswordSyncKey.toString()).exists(txn);
    final local = await _meta.record(notePasswordCheckKey).get(txn) as Map?;
    await _meta.record(notePasswordCheckKey).put(txn, {
      'updatedAt': version,
      'check': check,
      if (previousRevisions.isNotEmpty) _previousRevisionsKey: previousRevisions.toList(),
      'previousRevision': pending && local!.containsKey('previousRevision')
          ? local['previousRevision']
          : passwordRevision(previous),
    });
    await _pending.record(notePasswordSyncKey.toString()).put(txn, version);
    return (check: check, updatedAt: version);
  }

  /// Replaces exactly the locked notes that were read for password rotation.
  /// Date Edited, titles and the rest of the note metadata stay unchanged.
  Future<NotePasswordState?> replaceLocks({
    required NotePasswordState expectedPassword,
    required List<Note> expectedNotes,
    required Map<String, Map<String, Object?>> envelopes,
    required Map<String, Object?> passwordCheck,
    required Iterable<String> previousRevisions,
  }) => _db.transaction((txn) async {
    if (!samePasswordState(expectedPassword, await _passwordState(txn))) return null;
    final notes = await _rotationNotes(txn, expectedPassword);
    if (notes.length != expectedNotes.length) return null;
    final expectedById = {for (final note in expectedNotes) note.id: note};
    for (final note in notes) {
      final expected = expectedById[note.id];
      if (expected?.updatedAt != note.updatedAt ||
          !mapEquals(expected?.lock, note.lock) ||
          !envelopes.containsKey(note.id)) {
        return null;
      }
    }
    final state = await _putPasswordCheck(
      txn,
      passwordCheck,
      expectedPassword,
      previousRevisions: previousRevisions,
    );
    final now = _now();
    for (final note in notes) {
      await _putNote(
        note.copyWith(
          lock: () => {...envelopes[note.id]!, lockRevisionKey: passwordRevision(state)!},
          updatedAt: _nextVersion(now, note.updatedAt),
        ),
        txn,
      );
    }
    return state;
  });

  /// Note Options. Not a content edit, so Date Edited stays.
  Future<Note?> setNoteOptions(
    String id, {
    bool? readOnly,
    NoteTextSize? textSize,
    NoteFont? font,
    AttachmentView? attachmentView,
    MathResults? mathResults,
    PageBackground? pageBackground,
    Note? expected,
  }) => _update(
    id,
    where: (note) => note.visible && (expected == null || sameEditBase(expected, note)),
    (n) => n.copyWith(
      readOnly: readOnly,
      textSize: textSize,
      font: font,
      attachmentView: attachmentView,
      mathResults: mathResults,
      pageBackground: pageBackground,
    ),
  );

  Future<void> setPinned(String id, bool pinned) => _update(id, (n) => n.copyWith(pinned: pinned));

  Future<void> moveNote(String id, String folderId) => moveNotes([id], folderId);

  Future<void> moveNotes(Iterable<String> ids, String folderId) => _db.transaction((txn) async {
    final destination = await _liveDestination(folderId, txn);
    for (final id in ids) {
      final json = await _notes.record(id).get(txn);
      if (json == null) continue;
      final note = Note.fromStoredJson(json);
      if (!note.visible) continue;
      await _putNote(
        note.copyWith(folderId: destination, updatedAt: _nextVersion(_now(), note.updatedAt)),
        txn,
      );
    }
  });

  Future<String> _liveDestination(String folderId, DatabaseClient txn) async {
    if (folderId == defaultFolderId) return folderId;
    final folder = await _folders.record(folderId).get(txn);
    return folder != null && Folder.fromJson(folder).visible ? folderId : defaultFolderId;
  }

  Future<void> trashNote(String id) =>
      _update(id, (n) => n.copyWith(deletedAt: () => _now(), pinned: false));

  /// Moves the selected live notes to Recently Deleted in one transaction.
  Future<void> trashSelectedNotes(Set<String> ids) => _db.transaction((txn) async {
    final now = _now();
    for (final id in ids) {
      final json = await _notes.record(id).get(txn);
      if (json == null) continue;
      final note = Note.fromStoredJson(json);
      if (!note.visible) continue;
      await _putNote(
        note.copyWith(
          deletedAt: () => now,
          updatedAt: _nextVersion(now, note.updatedAt),
          pinned: false,
        ),
        txn,
      );
    }
  });

  Future<void> restoreNote(String id) => _db.transaction((txn) async {
    final json = await _notes.record(id).get(txn);
    if (json == null) return;
    final note = Note.fromStoredJson(json);
    if (note.inTrash) await _restoreNote(note, txn);
  });

  Future<void> _restoreNote(Note note, DatabaseClient txn) async {
    await _putNote(
      note.copyWith(
        folderId: await _liveDestination(note.folderId, txn),
        deletedAt: () => null,
        trashRootId: () => null,
        updatedAt: _nextVersion(_now(), note.updatedAt),
      ),
      txn,
    );
  }

  /// Deletes a note for good. A tombstone stays so other devices delete it too.
  Future<void> purgeNote(String id) => _update(id, _purgedNote);

  Note _purgedNote(Note note) => note.copyWith(
    purged: true,
    pageBackground: PageBackground.none,
    trashRootId: () => null,
    lock: () => null,
    document: const {},
    title: '',
    preview: '',
    plainText: '',
    tags: const [],
  );

  Future<void> emptyTrash() =>
      _db.transaction((txn) => _purgeTrash(txn, Filter.notNull('deletedAt')));

  Future<void> purgeExpiredTrash() => _db.transaction((txn) {
    final cutoff = _now() - trashRetention.inMilliseconds;
    return _purgeTrash(txn, Filter.lessThanOrEquals('deletedAt', cutoff), keepEditsAfter: cutoff);
  });

  /// An expiry must lose to any edit that this device has not seen yet, so it takes the
  /// lowest version that still replaces the deleted item.
  int _purgeVersion(int current, {required bool expired}) =>
      expired ? current + 1 : _nextVersion(_now(), current);

  Future<void> _purgeTrash(DatabaseClient txn, Filter match, {int? keepEditsAfter}) async {
    final filter = Filter.and([Filter.notNull('deletedAt'), match]);
    final expired = keepEditsAfter != null;
    final removed = await _purgeFolders(txn, filter, expired: expired);
    final notes = await _notes.find(
      txn,
      finder: Finder(filter: Filter.and([filter, Filter.notEquals('purged', true)])),
    );
    await _forTrashRows(notes, (row) async {
      final note = Note.fromStoredJson(row.value);
      if (expired && note.editedAt > keepEditsAfter) return;
      await _putNote(
        _purgedNote(note).copyWith(updatedAt: _purgeVersion(note.updatedAt, expired: expired)),
        txn,
      );
    });
    await _separateTrashNotes(txn, removed);
  }

  Future<List<String>> _purgeFolders(
    DatabaseClient txn,
    Filter filter, {
    bool expired = false,
  }) async {
    final removed = <String>[];
    final folders = await _folders.find(
      txn,
      finder: Finder(filter: Filter.and([filter, Filter.notEquals('removed', true)])),
    );
    await _forTrashRows(folders, (row) async {
      final folder = Folder.fromJson(row.value);
      removed.add(folder.id);
      await _putFolder(
        folder.copyWith(
          removed: true,
          deletedAt: () => null,
          trashRootId: () => null,
          updatedAt: _purgeVersion(folder.updatedAt, expired: expired),
        ),
        txn,
      );
    });
    return removed;
  }

  Future<void> _separateTrashNotes(DatabaseClient txn, List<String> roots) async {
    if (roots.isEmpty) return;
    final notes = await _notes.find(
      txn,
      finder: Finder(
        filter: Filter.and([Filter.inList('trashRootId', roots), Filter.notEquals('purged', true)]),
      ),
    );
    await _forTrashRows(notes, (row) async {
      final note = Note.fromStoredJson(row.value);
      // The folder tombstone already syncs this change. Keep the note version
      // so an explicit note tombstone can still apply when it arrives.
      await _notes.record(note.id).put(txn, _standaloneTrashNote(note).toStoredJson());
    });
  }

  // Keep the folder and note tombstones atomic while letting frames run
  // between groups of writes.
  Future<void> _forTrashRows<T>(List<T> rows, Future<void> Function(T row) apply) async {
    const rowsPerChunk = 32;
    for (var i = 0; i < rows.length; i++) {
      if (i > 0 && i % rowsPerChunk == 0) await Future<void>.delayed(Duration.zero);
      await apply(rows[i]);
    }
  }

  Note _standaloneTrashNote(Note note) {
    final now = _now();
    return note.copyWith(
      folderId: defaultFolderId,
      trashRootId: () => null,
      deletedAt: () => max(note.deletedAt ?? now, note.editedAt),
    );
  }

  /// The most recently edited notes, for the note link picker.
  Future<List<Note>> recentNotes({int limit = 5}) async {
    final notes = await _notesWhere(_db, (n) => n.visible)
      ..sort((a, b) => b.editedAt.compareTo(a.editedAt));
    return notes.take(limit).toList();
  }

  Future<List<Note>> search(String query) async {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    if (kIsWeb) {
      final rows = getClient(_db).getSembastStore(_notes).currentRecords;
      final matches = <Note>[];
      for (final row in rows) {
        final fields = row.rawValue as Map<String, Object?>;
        if (fields['purged'] == true || fields['deletedAt'] != null) continue;
        final plainText = Note.expandStoredJson(fields)['plainText'] as String? ?? '';
        if (plainText.toLowerCase().contains(needle)) {
          matches.add(Note.fromStoredJson(row.value as Map<String, Object?>));
        }
      }
      return matches;
    }
    return _notesWhere(_db, (n) => n.visible && n.plainText.toLowerCase().contains(needle));
  }

  // Backup

  Future<void> _scrubLegacyLockedRows() async {
    const version = 'migration.scrubLockedBody';
    if (await readMeta<Object>(version) == 'done') return;
    final needsCompaction = await _db.transaction((txn) async {
      final state = await _meta.record(version).get(txn);
      if (state != null) return state == 'compact';
      var changed = false;
      for (final store in [_notes, _lockRecoveries]) {
        for (final row in await store.find(txn, finder: Finder(filter: Filter.notNull('lock')))) {
          final note = Note.fromJson(row.value);
          final projected = _sealedNote(note, note.lock!, note.title);
          final cleanDocument = jsonEncode(note.document) == jsonEncode(projected.document);
          if (cleanDocument &&
              note.preview.isEmpty &&
              note.plainText == note.title &&
              note.tags.isEmpty) {
            continue;
          }
          // Old edits could also replace the title with text from the clear document.
          final scrubbed = _sealedNote(note, note.lock!, '');
          await store.record(row.key).put(txn, scrubbed.toJson());
          changed = true;
        }
      }
      await _meta.record(version).put(txn, changed ? 'compact' : 'done');
      return changed;
    });
    if (needsCompaction) {
      // Sembast can still hold an older row in its append-only database file.
      if (await _compact()) await _meta.record(version).put(_db, 'done');
    }
  }

  Future<void> _migrateNoteText() async {
    final checkpoint = _meta.record(_noteTextMigrationKey);
    if (await checkpoint.get(_db) == 'done') return;
    final keys = await _notes.findKeys(
      _db,
      finder: Finder(
        filter: Filter.and([
          Filter.isNull('lock'),
          Filter.notEquals('purged', true),
          Filter.custom((row) => Note.hasLongPlainText(row['plainText'])),
        ]),
      ),
    );
    final needsCompaction = await _db.transaction((txn) async {
      final state = await checkpoint.get(txn);
      if (state == 'done') return false;
      if (state == 'running') return true;
      // Make the need to compact durable before appending any rewritten rows.
      await checkpoint.put(txn, keys.isEmpty ? 'done' : 'running');
      return keys.isNotEmpty;
    });
    if (!needsCompaction) return;
    for (var start = 0; start < keys.length; start += _noteTextMigrationBatch) {
      final batch = keys.skip(start).take(_noteTextMigrationBatch);
      await _db.transaction((txn) async {
        for (final key in batch) {
          final record = _notes.record(key);
          final original = await record.get(txn);
          // Another tab can compact this row between the scan and this transaction.
          if (original == null || !Note.hasLongPlainText(original['plainText'])) continue;
          final compact = Note.compactJsonForStorage(original);
          if (!identical(original, compact)) await record.put(txn, compact);
        }
      });
    }
    if (await _compact()) await checkpoint.put(_db, 'done');
  }

  /// Stored records for encoding a backup outside the UI isolate.
  Future<BackupRows> backupRows() => _db.transaction(
    (txn) async => (
      folders: [for (final row in await _folders.find(txn)) row.value],
      notes: [
        for (final row in await _notes.find(
          txn,
          finder: Finder(filter: Filter.notEquals('purged', true)),
        ))
          row.value,
      ],
      recoveries: {for (final row in await _lockRecoveries.find(txn)) row.key: row.value},
      settings: await _metaEntries(txn, 'pref.'),
      passwordCheck: (await _passwordState(txn)).check,
    ),
  );

  final _openNoteEditors = <String, Set<Iterable<String> Function()>>{};

  /// Defer rewrites and keep media while an editor holds a document it can save.
  void Function() holdNoteForEditing(String id, {Iterable<String> Function()? blobIds}) {
    final editors = _openNoteEditors.putIfAbsent(id, () => {});
    Iterable<String> roots() => blobIds?.call() ?? const [];
    editors.add(roots);
    return () {
      if (editors.remove(roots) && editors.isEmpty) _openNoteEditors.remove(id);
    };
  }

  bool hasOpenNoteEditor(String id) => _openNoteEditors.containsKey(id);

  StoreRef<String, Map<String, Object?>> _blobMigrationRows(bool recovery) =>
      recovery ? _lockRecoveries : _notes;

  Future<List<String>> blobMigrationKeys({required bool recovery, String? after}) =>
      _blobMigrationRows(recovery).findKeys(
        _db,
        finder: Finder(
          filter: Filter.and([
            Filter.isNull('lock'),
            Filter.notEquals('purged', true),
            if (after != null) Filter.greaterThan(Field.key, after),
          ]),
          sortOrders: [SortOrder(Field.key)],
        ),
      );

  Future<Note?> blobMigrationNote(String key, {required bool recovery}) async {
    final json = await _blobMigrationRows(recovery).record(key).get(_db);
    if (json == null) return null;
    return recovery ? Note.fromJson(json) : Note.fromStoredJson(json);
  }

  Future<List<String>> replaceBlobMigrationDocuments(
    List<BlobMigrationRewrite> rewrites, {
    required bool recovery,
  }) => _db.transaction((txn) async {
    final deferred = <String>[];
    final rows = _blobMigrationRows(recovery);
    for (final (:key, :expected, :document) in rewrites) {
      final row = rows.record(key);
      final json = await row.get(txn);
      if (json == null) continue;
      final current = recovery ? Note.fromJson(json) : Note.fromStoredJson(json);
      if (current.locked ||
          current.purged ||
          !sameEditBase(expected, current) ||
          (!recovery && hasOpenNoteEditor(key))) {
        deferred.add(key);
        continue;
      }
      // A storage rewrite keeps the original revision and any queued user edit.
      final updated = current.copyWith(document: document);
      await row.put(txn, recovery ? updated.toJson() : updated.toStoredJson());
    }
    return deferred;
  });

  Future<bool> compactAfterBlobMigration() => _compact();

  /// Removes old rows from the file. False means that there was no space for
  /// it, and the caller tries again at the next start.
  Future<bool> _compact() async {
    await _db.compact();
    return StorageHealth.of(_db)?.compacted ?? true;
  }

  /// Take the root snapshot and sweep before another transaction changes any
  /// note or queue. The pending sync store contains keys and versions only.
  Future<void> sweepBlobRoots(
    DateTime now,
    Future<Map<String, int>> Function(Set<String>, Map<String, int>, DateTime?) sweep,
  ) => _db.transaction((txn) async {
    final lastSweep = _meta.record('maintenance.blobGc.lastRun');
    final last = await lastSweep.get(txn) as int?;
    final previous = last == null ? null : DateTime.fromMillisecondsSinceEpoch(last);
    if (previous != null && now.difference(previous) < const Duration(days: 1)) return;
    final orphanRecord = _meta.record('maintenance.blobGc.orphans');
    final firstSeen = (await orphanRecord.get(txn) as Map?)?.cast<String, int>() ?? const {};
    final roots = <String>{};
    for (final store in [_notes, _lockRecoveries]) {
      for (final row in await store.find(txn)) {
        if (row.value['document'] case final Map document) {
          roots.addAll(noteBlobIds(document.cast<String, Object?>()));
        }
      }
    }
    for (final queue in (await _metaEntries(txn, 'sync.blobDownloads.')).values.whereType<List>()) {
      roots.addAll(queue.whereType<String>());
    }
    for (final editors in _openNoteEditors.values) {
      for (final editor in editors) {
        roots.addAll(editor());
      }
    }
    await orphanRecord.put(txn, await sweep(roots, firstSeen, previous));
    await lastSweep.put(txn, now.millisecondsSinceEpoch);
  });

  /// Every folder, removed ones included, for a backup.
  Future<List<Folder>> allFolders() async =>
      (await _folders.find(_db)).map((r) => Folder.fromJson(r.value)).toList();

  /// Every note that still holds content, Recently Deleted included.
  Future<List<Note>> allNotes() => _notesWhere(_db, (n) => !n.purged);

  /// The meta entries whose key starts with [prefix], such as the `pref.` settings.
  Future<Map<String, Object?>> metaEntries(String prefix) => _metaEntries(_db, prefix);

  Future<Map<String, Object?>> _metaEntries(DatabaseClient client, String prefix) async => {
    for (final r in await _meta.find(
      client,
      finder: Finder(filter: Filter.custom((r) => (r.key as String).startsWith(prefix))),
    ))
      r.key: r.value,
  };

  Future<List<Note>> backupCandidates(Iterable<Note> notes, {required bool asNew}) =>
      _db.transaction((txn) async {
        final candidates = <Note>[];
        for (final note in notes) {
          if (await _shouldRestore(txn, note, asNew)) candidates.add(note);
        }
        return candidates;
      });

  Future<List<BackupRecovery>> backupRecoveryCandidates(
    Iterable<({String? key, Note note})> recoveries, {
    required bool asNew,
  }) => _db.transaction((txn) async {
    final candidates = <BackupRecovery>[];
    final seen = <String>{};
    for (final (:key, :note) in recoveries) {
      if (!note.locked || note.purged || note.lock?[deviceDraftLockKey] == true) continue;
      final prefix = _lockRecoveryPrefix(note);
      final identity = key != null && key.startsWith(prefix) && key.length > prefix.length
          ? key
          : _lockRecoveryKey(note);
      if (asNew || (seen.add(identity) && !await _lockRecoveries.record(identity).exists(txn))) {
        candidates.add((key: identity, note: note));
      }
    }
    return candidates;
  });

  Future<bool> _shouldRestore(DatabaseClient txn, Note note, bool asNew) async {
    if (note.purged) return false;
    if (asNew) return true;
    final local = await _notes.record(note.id).get(txn);
    return local == null ||
        (local['purged'] != true && (local['updatedAt'] as int) < note.updatedAt);
  }

  /// Adds verified records from a backup. A copy has a fresh id and sync version.
  Future<int> mergeBackup({
    required Iterable<Folder> folders,
    required Iterable<Note> notes,
    Iterable<BackupRecovery> recoveries = const [],
    Map<String, Object?> settings = const {},
    bool asNew = false,
    NotePasswordState? verifiedPassword,
  }) => _db.transaction((txn) async {
    final candidates = <Note>[];
    for (final note in notes) {
      if (await _shouldRestore(txn, note, asNew)) candidates.add(note);
    }
    if ((candidates.any((note) => note.locked) || recoveries.isNotEmpty) &&
        (verifiedPassword == null ||
            !samePasswordState(verifiedPassword, await _passwordState(txn)))) {
      throw const FormatException('The Notes password changed. Try restoring again.');
    }
    final copiedFolders =
        asNew && (folders.isNotEmpty || candidates.isNotEmpty || recoveries.isNotEmpty)
        ? await _copyBackupFolders(txn, folders)
        : const <String, String>{};
    var changed = copiedFolders.length;
    if (!asNew) {
      for (final folder in folders) {
        final local = await _folders.record(folder.id).get(txn);
        if (local != null && (local['updatedAt'] as int) >= folder.updatedAt) continue;
        await _putFolder(folder, txn);
        changed++;
      }
    }
    String? copiedDestination(Note note) =>
        copiedFolders[note.folderId] ?? copiedFolders[defaultFolderId];
    for (final note in candidates) {
      final restored = asNew ? await _newCopy(txn, note, folderId: copiedDestination(note)) : note;
      await _putNote(restored, txn);
      changed++;
    }
    for (final (:key, :note) in recoveries) {
      final restored = asNew ? await _newCopy(txn, note, folderId: copiedDestination(note)) : note;
      final recoveryKey = asNew ? _lockRecoveryKey(restored) : key;
      if (await _lockRecoveries.record(recoveryKey).exists(txn)) continue;
      // Keep the archive identity after resealing so merging it again is a no-op.
      await _writeLockRecovery(txn, restored, key: recoveryKey);
      changed++;
    }
    if (!asNew) {
      for (final entry in settings.entries) {
        if (await _meta.record(entry.key).exists(txn)) continue;
        await _meta.record(entry.key).put(txn, entry.value);
      }
    }
    return changed;
  });

  Future<Map<String, String>> _copyBackupFolders(
    DatabaseClient txn,
    Iterable<Folder> folders,
  ) async {
    final now = _now();
    final root = Folder(id: _uuid.v4(), name: 'Restored Notes', createdAt: now, updatedAt: now);
    await _putFolder(root, txn);
    final restored = {defaultFolderId: root.id};
    // Recover trashed folders as live copies, and follow the same cycle-safe tree as the UI.
    final tree = FolderTree([
      for (final folder in folders)
        if (!folder.removed) folder.copyWith(deletedAt: () => null, trashRootId: () => null),
    ]);
    final parents = [root.id];
    for (final (:folder, :depth) in tree.rows()) {
      final id = folder.id == defaultFolderId ? root.id : _uuid.v4();
      if (folder.id != defaultFolderId) {
        await _putFolder(
          Folder(
            id: id,
            name: folder.name,
            createdAt: now,
            updatedAt: now,
            parentId: parents[depth],
            appearance: folder.appearance,
          ),
          txn,
        );
        restored[folder.id] = id;
      }
      parents.length = depth + 1;
      parents.add(id);
    }
    return restored;
  }

  // Settings and sync state

  Future<List<String>> pendingBlobDownloads(String endpoint) async =>
      (await readMeta<List>('sync.blobDownloads.$endpoint'))?.cast<String>() ?? const [];

  Future<void> updateBlobDownloads(
    String endpoint, {
    Set<String> add = const {},
    Set<String> remove = const {},
  }) => _db.transaction((txn) async {
    final record = _meta.record('sync.blobDownloads.$endpoint');
    final ids = ((await record.get(txn) as List?) ?? const []).cast<String>().toSet();
    ids.addAll(add);
    ids.removeAll(remove);
    if (ids.isEmpty) {
      await record.delete(txn);
    } else {
      await record.put(txn, ids.toList());
    }
  });

  Future<T?> readMeta<T>(String key) async => await _meta.record(key).get(_db) as T?;

  Future<Map<String, Object?>> readMetaEntries(List<String> keys) async {
    final rows = await _meta.records(keys).getSnapshots(_db);
    return {
      for (final row in rows)
        if (row != null) row.key: row.value,
    };
  }

  Stream<Map<String, Object?>> watchMetaEntries(List<String> keys) => _meta
      .query(finder: Finder(filter: Filter.inList(Field.key, keys)))
      .onSnapshots(_db)
      .map((rows) => {for (final row in rows) row.key: row.value});

  Future<void> writeMeta(String key, Object? value) => _meta.record(key).put(_db, value);

  Future<void> writeMetaEntries(Map<String, Object?> values) =>
      _db.transaction((txn) => _putMetaEntries(txn, values));

  Future<void> _putMetaEntries(DatabaseClient txn, Map<String, Object?> values) async {
    for (final entry in values.entries) {
      await _meta.record(entry.key).put(txn, entry.value);
    }
  }

  Future<bool> replaceMetaIfCurrent(String key, Object? previous, Object? next) =>
      _db.transaction((txn) async {
        final record = _meta.record(key);
        if (await record.get(txn) != previous) return false;
        await record.put(txn, next);
        return true;
      });

  Future<void> deleteMeta(String key) => _meta.record(key).delete(_db);

  Stream<T?> watchMeta<T>(String key) =>
      _meta.record(key).onSnapshot(_db).map((r) => r?.value as T?);

  Future<List<LockRecovery>> lockRecoveries() => _db.transaction((txn) async {
    final revision = passwordRevision(await _passwordState(txn));
    final previous = await _previousRevisions(txn);
    return [
      for (final row in await _lockRecoveries.find(txn))
        (key: row.key, note: Note.fromJson(row.value), fromSync: true),
      for (final note in await _lockedNotes(txn))
        if (note.lock?[lockRevisionKey] case final String sealed
            when sealed != revision && !previous.contains(sealed))
          (key: note.id, note: note, fromSync: false),
    ];
  });

  Future<bool> restoreLockedRecovery(
    LockRecovery recovery, {
    required Map<String, Object?> envelope,
    required String title,
    required NotePasswordState password,
  }) => _db.transaction((txn) async {
    if (!samePasswordState(password, await _passwordState(txn))) return false;
    final revision = passwordRevision(password);
    if (revision == null) return false;
    final source = recovery.note;
    final sealed = {...envelope, lockRevisionKey: revision};
    if (recovery.fromSync) {
      if (!await _lockRecoveries.record(recovery.key).exists(txn)) return false;
      await _putNote(_sealedNote(await _newCopy(txn, source), sealed, title), txn);
      await _lockRecoveries.record(recovery.key).delete(txn);
    } else {
      final current = await _notes.record(source.id).get(txn);
      if (current == null || !sameEditBase(source, Note.fromJson(current))) return false;
      final updated = source.copyWith(updatedAt: _nextVersion(_now(), source.updatedAt));
      await _putNote(
        _sealedNote(updated, {
          ...sealed,
          if (source.lock?['mac'] case final String mac) _rotationBaseKey: mac,
        }, title),
        txn,
      );
    }
    return true;
  });

  String _lockRecoveryPrefix(Note note) => '${note.id}/${note.updatedAt}/';

  String _lockRecoveryKey(Note note) => "${_lockRecoveryPrefix(note)}${note.lock!['mac']}";

  Future<LockRecovery> _writeLockRecovery(DatabaseClient txn, Note note, {String? key}) async {
    final recoveryKey = key ?? _lockRecoveryKey(note);
    final sealed = _sealedNote(note, note.lock!, note.title);
    await _lockRecoveries.record(recoveryKey).put(txn, sealed.toJson());
    return (key: recoveryKey, note: sealed, fromSync: true);
  }

  Future<bool> discardDeviceDraft(LockRecovery recovery) => _db.transaction((txn) async {
    if (!recovery.fromSync) return false;
    final row = _lockRecoveries.record(recovery.key);
    final stored = await row.get(txn);
    if ((stored?['lock'] as Map?)?[deviceDraftLockKey] != true) return false;
    await row.delete(txn);
    return true;
  });

  Future<void> _quarantine(DatabaseClient txn, Map<String, Object?> json) async {
    await _writeLockRecovery(txn, Note.fromJson(json));
  }

  Stream<bool> watchQuarantinedNotes() => _lockRecoveries
      .query(finder: Finder(limit: 1))
      .onSnapshots(_db)
      .map((rows) => rows.isNotEmpty)
      .distinct();

  Future<LockRecovery> quarantineDraft(Note base, Map<String, Object?> envelope) =>
      _db.transaction((txn) => _writeLockRecovery(txn, base.copyWith(lock: () => envelope)));

  // On web the key is origin-scoped browser storage. That separates it from
  // the notes database, but scripts running on the same origin can access it.
  static const _defaultDraftStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
  );
  final FlutterSecureStorage _draftStorage;
  bool _draftStorageReady = false;

  Future<List<int>?> deviceDraftKey({bool create = false}) => _db.transaction((txn) async {
    final legacy = _meta.record(_deviceDraftKey);
    final saved = (await legacy.get(txn) as List?)?.cast<int>();
    if (saved != null) {
      try {
        final encoded = base64Encode(saved);
        await _draftStorage.write(key: _deviceDraftKey, value: encoded);
        await _verifyDraftKeyWrite(encoded);
      } on Exception {
        // Keep recoveries readable and retry migration on the next access.
        if (!create) return saved;
        rethrow;
      }
      await legacy.delete(txn);
      await _meta.record(_draftKeyCompaction).put(txn, true);
      return saved;
    }
    final encoded = await _draftStorage.read(key: _deviceDraftKey);
    if (encoded != null) {
      if (create && !_draftStorageReady) await _verifyDraftKeyWrite(encoded);
      return base64Decode(encoded);
    }
    if (!create) return null;
    final bytes = SecretKeyData.random(length: 32).bytes;
    final value = base64Encode(bytes);
    await _draftStorage.write(key: _deviceDraftKey, value: value);
    await _verifyDraftKeyWrite(value);
    return bytes;
  });

  Future<void> _verifyDraftKeyWrite(String expected) async {
    if (!kIsWeb && Platform.isAndroid) {
      await const MethodChannel('raynotes/android').invokeMethod<void>('commitDraftKey');
    }
    if (await _draftStorage.read(key: _deviceDraftKey) != expected) {
      throw const FormatException('Could not verify the recovery draft key.');
    }
    _draftStorageReady = true;
  }

  Future<bool> hasLockRecoveries() async {
    if (await _lockRecoveries.count(_db) > 0) return true;
    final revision = passwordRevision(await _passwordState(_db));
    final previous = await _previousRevisions(_db);
    const field = 'lock.$lockRevisionKey';
    return await _notes.findFirst(
          _db,
          finder: Finder(
            filter: Filter.and([
              Filter.notEquals('purged', true),
              Filter.notNull(field),
              Filter.notEquals(field, revision),
              for (final old in previous) Filter.notEquals(field, old),
            ]),
          ),
        ) !=
        null;
  }

  Future<Set<String>> _previousRevisions(DatabaseClient client) async {
    final check = await _meta.record(notePasswordCheckKey).get(client) as Map?;
    return ((check?[_previousRevisionsKey] as List?) ?? const []).whereType<String>().toSet();
  }

  Future<bool> hasLocalSyncCopies() async =>
      await _notes.findFirst(
        _db,
        finder: Finder(
          filter: Filter.and([
            Filter.custom((row) => isLocalSyncCopy(row.key as String)),
            Filter.notEquals('purged', true),
          ]),
        ),
      ) !=
      null;

  /// Local changes not yet confirmed by the sync backend.
  Future<List<SyncRecord>> pendingChanges() => _db.transaction((txn) async {
    final records = <SyncRecord>[];
    // A new check carries the encrypted history needed before any envelopes arrive.
    final pending = await _pending.find(txn, finder: Finder(sortOrders: [SortOrder(Field.key)]));
    String? newRevision;
    for (final entry in pending) {
      final key = SyncKey.parse(entry.key);
      final json = switch (key.kind) {
        SyncKind.note => await _notes.record(key.id).get(txn),
        SyncKind.folder => await _folders.record(key.id).get(txn),
        SyncKind.lock =>
          (await _meta.record(notePasswordCheckKey).get(txn) as Map?)?.cast<String, Object?>(),
      };
      if (json != null) {
        if (key.kind == SyncKind.lock && json[_previousRevisionsKey] != null) {
          newRevision = (json['check'] as Map)['salt'] as String;
        }
        var data = key.kind == SyncKind.note
            ? _safeNoteSyncData(Note.expandStoredJson(json))
            : json;
        if (newRevision != null && (data['lock'] as Map?)?[lockRevisionKey] == newRevision) {
          // Name the envelope that the new password replaces, if the server has one.
          final base = await _syncedNoteMacs.record(key.id).get(txn);
          final lock = _withoutRotationBase(data)['lock'] as Map;
          data = {
            ...data,
            'lock': {...lock.cast<String, Object?>(), _rotationBaseKey: ?base},
          };
        }
        records.add(
          SyncRecord(
            key: key,
            updatedAt: json['updatedAt'] as int,
            data: data,
            unlockBase: key.kind == SyncKind.note && json['lock'] == null
                ? await _unlockBases.record(key.id).get(txn)
                : null,
          ),
        );
      }
    }
    return records;
  });

  /// Marks every record pending, for a first sync with a new server. [settings] name that
  /// server and land in the same commit, so the app cannot close between the two.
  Future<void> markAllPending({Map<String, Object?> settings = const {}}) async {
    await _db.transaction((txn) async {
      await _putMetaEntries(txn, settings);
      final check = await _passwordState(txn);
      if (check.updatedAt case final int version) {
        await _pending.record(notePasswordSyncKey.toString()).put(txn, version);
      }
      for (final r in await _notes.find(txn)) {
        if (isLocalSyncCopy(r.key)) continue;
        final version = r.value['updatedAt'] as int;
        final pending = _pending.record(SyncKey(SyncKind.note, r.key).toString());
        // An earlier app version synced this lock without a record of its version.
        if (r.value['lock'] case final Map lock when !await pending.exists(txn)) {
          await _rememberServerLock(txn, r.key, lock, version);
        }
        await pending.put(txn, version);
      }
      for (final r in await _folders.find(txn)) {
        await _pending
            .record(SyncKey(SyncKind.folder, r.key).toString())
            .put(txn, r.value['updatedAt'] as int);
      }
    });
  }

  /// Remembers the lock changes in [records] before they are sent. If the reply is lost, the
  /// server can hold one of them, and the device must recognize it as its own change.
  Future<void> recordLockUploads(Iterable<SyncRecord> records) async {
    final changes = records.where((record) => _lockChange(record) != null).toList();
    if (changes.isEmpty) return;
    await _db.transaction((txn) async {
      for (final record in changes) {
        final uploads = _lockUploads.record(record.key.toString());
        final change = _lockChange(record);
        final sent = await uploads.get(txn) ?? const [];
        if (!sent.contains(change)) await uploads.put(txn, [...sent, change]);
      }
    });
  }

  Future<bool> hasUnconfirmedLockUploads() async => await _lockUploads.count(_db) > 0;

  Future<bool> hasSyncedLocks() async => await _serverLockVersions.count(_db) > 0;

  /// What identifies a lock change: the new password, the new envelope, or the unlock's time.
  Object? _lockChange(SyncRecord record) =>
      (record.data['check'] as Map?)?['salt'] ??
      (record.data['lock'] as Map?)?['mac'] ??
      (record.unlockBase == null ? null : record.updatedAt);

  Future<void> _clearPending(DatabaseClient txn, SyncKey key) async {
    await _pending.record(key.toString()).delete(txn);
    await _lockUploads.record(key.toString()).delete(txn);
  }

  /// Clears a pending change unless the record changed again after [updatedAt].
  Future<void> markSynced(
    SyncKey key,
    int updatedAt, {
    String? acceptedRevision,
    Map? acceptedLock,
  }) => markSyncedBatch([
    (
      key: key,
      updatedAt: updatedAt,
      acceptedRevision: acceptedRevision,
      acceptedLock: acceptedLock,
    ),
  ]);

  /// Acknowledges one or more uploads without marking a later local edit synced.
  Future<void> markSyncedBatch(List<SyncAcknowledgment> accepted) => _db.transaction((txn) async {
    for (final (:key, :updatedAt, :acceptedRevision, :acceptedLock) in accepted) {
      if (key.kind == SyncKind.note) {
        await _rememberServerLock(txn, key.id, acceptedLock, updatedAt);
      }
      await _lockUploads.record(key.toString()).delete(txn);
      final pending = _pending.record(key.toString());
      final pendingAt = await pending.get(txn);
      if (pendingAt == null) continue;
      final note = key.kind == SyncKind.note ? await _notes.record(key.id).get(txn) : null;
      final currentAt = (note?['updatedAt'] as int?) ?? pendingAt;
      if (currentAt <= updatedAt) {
        await pending.delete(txn);
        if (key.kind == SyncKind.note) await _unlockBases.record(key.id).delete(txn);
      } else if (acceptedLock?['mac'] case final String mac when note?['lock'] == null) {
        // The user removed the lock while this envelope was on its way.
        await _unlockBases.record(key.id).put(txn, mac);
      } else if (acceptedRevision != null && key == notePasswordSyncKey) {
        final local = (await _meta.record(notePasswordCheckKey).get(txn) as Map)
            .cast<String, Object?>();
        await _meta.record(notePasswordCheckKey).put(txn, {
          ...local,
          'previousRevision': acceptedRevision,
        });
      }
    }
  });

  /// Applies records from another device. The newer `updatedAt` wins; a local
  /// change that is newer stays pending and reaches the server on the next push.
  Future<int> applyRemote(
    Iterable<SyncRecord> records, {
    ChangedFolders? reconcileAfterPull,
    Iterable<SyncRecord> rejectedLocks = const [],
    Set<SyncKey> rejectedPlaintext = const {},
    bool preservePending = false,
    Set<SyncKey> preservePendingNotes = const {},
  }) async {
    var applied = 0;
    final affected = reconcileAfterPull ?? ChangedFolders();
    await _db.transaction((txn) async {
      final rejected = rejectedLocks.map((record) => record.key).toSet();
      for (final record in records.where((record) => record.key == notePasswordSyncKey)) {
        if (preservePending && await _pending.record(record.key.toString()).exists(txn)) continue;
        if (await _applyPasswordCheck(txn, record, rejected.contains(record.key))) applied++;
      }
      for (final record in rejectedLocks) {
        if (record.key.kind == SyncKind.note) await _quarantineRejectedLock(txn, record);
      }
      final revision = records.any((record) => record.data['lock'] != null)
          ? passwordRevision(await _passwordState(txn))
          : null;
      for (final record in records) {
        if (record.key.kind == SyncKind.lock) continue;
        // Keep ids even on a replay after a pull was interrupted between pages.
        affected.include(record);
        final store = record.key.kind == SyncKind.note ? _notes : _folders;
        final local = await store.record(record.key.id).get(txn);
        final isPending = await _pending.record(record.key.toString()).exists(txn);
        // A remote lock still takes effect while the local edit waits for a blob.
        if (isPending &&
            (preservePending ||
                (preservePendingNotes.contains(record.key) && record.data['lock'] == null))) {
          continue;
        }
        final localAt = local?['updatedAt'] as int?;
        final incomingLock = record.data['lock'] as Map?;
        final localLock = local?['lock'] as Map?;
        final localRevision = localLock?[lockRevisionKey];
        final uploads = _lockUploads.record(record.key.toString());
        final seenLockAt = await _serverLockVersions.record(record.key.id).get(txn);
        // Either only the reply to this device's own upload was lost, or a server that the device
        // has just moved to is behind. The local change continues from this version.
        final alreadyKnown =
            isPending &&
            ((await uploads.get(txn) ?? const []).contains(
                  incomingLock?['mac'] ?? record.updatedAt,
                ) ||
                (seenLockAt != null && record.updatedAt <= seenLockAt));
        if (alreadyKnown) {
          await _rememberServerLock(txn, record.key.id, incomingLock, record.updatedAt);
          if (incomingLock?['mac'] case final String mac when localLock == null) {
            await _unlockBases.record(record.key.id).put(txn, mac);
          }
          await uploads.delete(txn);
          if (localAt != null && localAt >= record.updatedAt) {
            await _keepUnseenEdit(txn, local!, record);
            continue;
          }
        }
        final supersedesLock =
            revision != null &&
            incomingLock?[lockRevisionKey] == revision &&
            localRevision != null &&
            localRevision != revision;
        final lockConflict =
            incomingLock != null &&
            local != null &&
            localLock == null &&
            (rejectedPlaintext.contains(record.key) ||
                (isPending &&
                    (localAt! < record.updatedAt ||
                        await _unlockBases.record(record.key.id).get(txn) != incomingLock['mac'])));
        if (!lockConflict && !supersedesLock && localAt != null && localAt >= record.updatedAt) {
          continue;
        }
        if (lockConflict && local['purged'] != true) {
          final copy = await _newCopy(txn, Note.fromStoredJson(local), localOnly: true);
          await _putNote(copy, txn);
        }
        if (supersedesLock && isPending) {
          await _quarantine(txn, local!);
        }
        if (record.key.kind == SyncKind.note) {
          await _rememberServerLock(txn, record.key.id, incomingLock, record.updatedAt);
          await _unlockBases.record(record.key.id).delete(txn);
        }
        final data = record.key.kind == SyncKind.note
            ? Note.compactJsonForStorage(_withoutRotationBase(_safeNoteSyncData(record.data)))
            : record.data;
        await store.record(record.key.id).put(txn, data);
        await _clearPending(txn, record.key);
        applied++;
      }
      if (reconcileAfterPull == null) await _reconcileFolders(affected, txn);
    });
    return applied;
  }

  /// A new password raises a note's version but not its edit time. So text that this device has
  /// not seen, on a server it has just moved to, can be newer than the text that replaces it.
  Future<void> _keepUnseenEdit(
    DatabaseClient txn,
    Map<String, Object?> local,
    SyncRecord record,
  ) async {
    if (local['purged'] == true || record.data['purged'] == true) return;
    final remote = Note.fromJson(record.data);
    if (remote.editedAt <= Note.fromStoredJson(local).editedAt) return;
    if (remote.locked) {
      await _writeLockRecovery(txn, remote);
    } else {
      await _putNote(await _newCopy(txn, remote, localOnly: true), txn);
    }
  }

  Future<void> _quarantineRejectedLock(DatabaseClient txn, SyncRecord record) async {
    final rejectedLock = record.data['lock'] as Map?;
    if (rejectedLock == null) return;
    await _quarantine(txn, record.data);
    final row = _notes.record(record.key.id);
    final local = await row.get(txn);
    final localLock = local?['lock'] as Map?;
    if (localLock == null ||
        (localLock[lockRevisionKey] ?? localLock['salt']) !=
            (rejectedLock[lockRevisionKey] ?? rejectedLock['salt'])) {
      return;
    }
    if (local!['updatedAt'] != record.updatedAt) await _quarantine(txn, local);
    await row.delete(txn);
    await _clearPending(txn, record.key);
  }

  /// Keeps rejected local envelopes as recoveries before restoring the server check.
  Future<bool> rejectPasswordRotation(SyncRecord submitted, SyncRecord remote) => _db.transaction((
    txn,
  ) async {
    final local = await _passwordState(txn);
    final revision = (submitted.data['check'] as Map)['salt'];
    if (passwordRevision(local) != revision || (remote.data['check'] as Map)['salt'] == revision) {
      return false;
    }
    for (final note in await _lockedNotes(txn)) {
      if (note.lock?[lockRevisionKey] != revision) continue;
      final key = SyncKey(SyncKind.note, note.id);
      if (!await _pending.record(key.toString()).exists(txn)) continue;
      await _writeLockRecovery(txn, note);
      await _notes.record(note.id).delete(txn);
      await _clearPending(txn, key);
    }
    return _applyPasswordCheck(txn, remote, true);
  });

  Future<bool> _applyPasswordCheck(DatabaseClient txn, SyncRecord record, bool rejected) async {
    final local = await _meta.record(notePasswordCheckKey).get(txn) as Map?;
    final check = (record.data['check'] as Map).cast<String, Object?>();
    final salt = check['salt'];
    final localSalt = (local?['check'] as Map?)?['salt'];
    if (localSalt == salt) return false;
    final pending = await _pending.record(notePasswordSyncKey.toString()).exists(txn);
    if (pending && !rejected) {
      if (local?['previousRevision'] == salt) return false;
      if ((local?[_previousRevisionsKey] as List?)?.contains(salt) ?? false) {
        // The server holds an earlier password of this device, whose reply was lost.
        await _meta.record(notePasswordCheckKey).put(txn, {
          ...local!.cast<String, Object?>(),
          'previousRevision': salt,
        });
        return false;
      }
    }
    await _meta.record(notePasswordCheckKey).put(txn, record.data);
    await _clearPending(txn, notePasswordSyncKey);
    return true;
  }

  Future<void> reconcileFolders(ChangedFolders ids) =>
      _db.transaction((txn) => _reconcileFolders(ids, txn));

  Future<void> _reconcileFolders(ChangedFolders changes, DatabaseClient txn) async {
    // Offline additions may still belong to a group another device has finished recovering.
    final recovered = <String>[];
    final purged = <String>[];
    for (final root in changes.trashRoots) {
      final json = await _folders.record(root).get(txn);
      if (json == null) continue;
      final folder = Folder.fromJson(json);
      if (folder.visible) recovered.add(root);
      if (folder.removed) purged.add(root);
    }
    if (purged.isNotEmpty) {
      await _purgeFolders(txn, Filter.inList('trashRootId', purged));
      // Only note tombstones delete notes. Newer notes can outlive their folders.
      await _separateTrashNotes(txn, purged);
    }
    if (recovered.isNotEmpty) {
      await _recoverGroup(txn, Finder(filter: Filter.inList('trashRootId', recovered)));
    }

    final unavailable = <String, Folder>{};
    for (final id in changes.parents) {
      if (id == defaultFolderId) continue;
      final json = await _folders.record(id).get(txn);
      if (json == null) continue;
      final folder = Folder.fromJson(json);
      if (!folder.visible) unavailable[id] = folder;
    }
    if (unavailable.isEmpty) return;
    await _trashOfflineChildren(unavailable, txn);
    final rows = await _notes.find(
      txn,
      finder: Finder(
        filter: Filter.and([
          Filter.inList('folderId', unavailable.keys.toList()),
          Filter.notEquals('purged', true),
        ]),
      ),
    );
    for (final row in rows) {
      final note = Note.fromStoredJson(row.value);
      final folder = unavailable[note.folderId]!;
      if (folder.removed) {
        if (note.visible) {
          final moved = _standaloneTrashNote(note);
          await _putNote(moved.copyWith(updatedAt: _nextVersion(_now(), note.updatedAt)), txn);
        } else {
          await _notes.record(note.id).put(txn, _standaloneTrashNote(note).toStoredJson());
        }
      } else if (note.visible) {
        await _trashWithFolder(note, folder.trashRootId ?? folder.id, _now(), txn);
      }
    }
  }

  Future<void> _trashOfflineChildren(Map<String, Folder> unavailable, DatabaseClient txn) async {
    final parents = unavailable.values.where((f) => f.inTrash).map((f) => f.id).toList();
    if (parents.isEmpty) return;
    final children = await _folders.find(
      txn,
      finder: Finder(
        filter: Filter.and([
          Filter.inList('parentId', parents),
          Filter.isNull('deletedAt'),
          Filter.notEquals('removed', true),
        ]),
      ),
    );
    if (children.isEmpty) return;
    final tree = await _readFolderTree(txn);
    for (final row in children) {
      final parent = unavailable[row.value['parentId']]!;
      unavailable.addAll(
        await _trashBranch(tree, row.key, parent.trashRootId ?? parent.id, parent.deletedAt!, txn),
      );
    }
  }

  int _nextVersion(int now, int current) => now > current ? now : current + 1;

  // Internals

  Future<void> _ensureDefaultFolder() async {
    if (await _folders.record(defaultFolderId).exists(_db)) return;
    // Timestamp 0 lets a rename from any device win over this local default.
    const folder = Folder(id: defaultFolderId, name: 'Notes', createdAt: 0, updatedAt: 0);
    await _folders.record(folder.id).put(_db, folder.toJson());
  }

  Future<Note?> _update(
    String id,
    FutureOr<Note?> Function(Note) change, {
    bool edited = false,
    bool Function(Note)? where,
    NotePasswordState? expectedPassword,
    String? expectedLockRevision,
    bool removingLock = false,
  }) async {
    Note? updated;
    await _db.transaction((txn) async {
      final json = await _notes.record(id).get(txn);
      if (json == null) return;
      final note = Note.fromStoredJson(json);
      if (where != null && !where(note)) return;
      if (expectedPassword != null || expectedLockRevision != null) {
        final current = await _passwordState(txn);
        if (expectedPassword != null && !samePasswordState(expectedPassword, current)) return;
        if (expectedLockRevision != null && expectedLockRevision != passwordRevision(current)) {
          return;
        }
      }
      final now = _now();
      final next = change(note);
      final changed = next is Future<Note?> ? await next : next;
      if (changed == null) return;
      if (removingLock) {
        await _rememberUnlockBase(txn, id, note.lock);
      }
      updated = changed.copyWith(
        updatedAt: _nextVersion(now, note.updatedAt),
        editedAt: edited ? now : null,
      );
      await _putNote(updated!, txn);
    });
    return updated;
  }

  Map<String, Object?> _safeNoteSyncData(Map<String, Object?> json) {
    if (json['purged'] != true && json['lock'] == null) return json;
    final note = Note.fromJson(json);
    return (note.purged ? _purgedNote(note) : _sealedNote(note, note.lock!, note.title)).toJson();
  }

  /// The base only matters to the server that receives the envelope.
  Map<String, Object?> _withoutRotationBase(Map<String, Object?> json) {
    final lock = json['lock'] as Map?;
    if (lock == null || !lock.containsKey(_rotationBaseKey)) return json;
    return {
      ...json,
      'lock': {...lock.cast<String, Object?>()}..remove(_rotationBaseKey),
    };
  }

  /// Records the lock, or its absence, in the version of a note that the server holds.
  Future<void> _rememberServerLock(DatabaseClient txn, String id, Map? lock, int version) async {
    final record = _syncedNoteMacs.record(id);
    if (lock?['mac'] case final String mac) {
      await record.put(txn, mac);
      final seen = _serverLockVersions.record(id);
      await seen.put(txn, max(version, await seen.get(txn) ?? 0));
    } else {
      await record.delete(txn);
    }
  }

  Future<void> _rememberUnlockBase(DatabaseClient txn, String id, Map? lock) async {
    if (lock == null) return;
    final base = await _syncedNoteMacs.record(id).get(txn) ?? lock['mac'] as String?;
    if (base != null) await _unlockBases.record(id).put(txn, base);
  }

  Future<void> _putNote(Note note, DatabaseClient db) async {
    final record = _notes.record(note.id);
    if (isLocalSyncCopy(note.id)) {
      await record.put(db, note.toStoredJson());
      return;
    }
    if (note.locked) await _unlockBases.record(note.id).delete(db);
    if (note.purged) {
      final previous = await record.get(db);
      await _rememberUnlockBase(db, note.id, previous?['lock'] as Map?);
    }
    final pending = _pending.record(SyncKey(SyncKind.note, note.id).toString());
    final queued = (!kIsWeb || note.locked) && await pending.exists(db);
    // Capture the base of an envelope first synced by an older app.
    if (note.locked && !queued) {
      final previous = await record.get(db);
      final lock = previous?['lock'] as Map?;
      await _rememberServerLock(db, note.id, lock, previous?['updatedAt'] as int? ?? 0);
    }
    await record.put(db, note.toStoredJson());
    // The current note row carries each new revision while the queue entry stays valid.
    if (kIsWeb || !queued) await pending.put(db, note.updatedAt);
  }

  Future<void> _putFolder(Folder folder, [DatabaseClient? client]) async {
    final db = client ?? _db;
    await _folders.record(folder.id).put(db, folder.toJson());
    await _pending.record(SyncKey(SyncKind.folder, folder.id).toString()).put(db, folder.updatedAt);
  }

  Future<List<Note>> _notesWhere(DatabaseClient client, bool Function(Note) test) async =>
      (await _notes.find(client)).map((r) => Note.fromStoredJson(r.value)).where(test).toList();

  List<Folder> _sortFolders(Iterable<Folder> folders) {
    final list = folders.toList()
      ..sort((a, b) {
        if (a.id == defaultFolderId) return -1;
        if (b.id == defaultFolderId) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return list;
  }
}

typedef _SummaryRecord = ({Object row, NoteSummary summary});

/// One committed Sembast snapshot feeds every list, including resumed routes.
class _NoteSummaryIndex {
  _NoteSummaryIndex(this._notes, this._db) {
    final query = _notes.query();
    // onKeys also fires for changed rows whose keys stay the same. The web
    // index can use that signal without asking Sembast for every note snapshot.
    final changes = kIsWeb ? query.onKeys(_db) : query.onSnapshots(_db);
    _subscription = changes
        .map((_) => _refresh())
        .listen(
          (snapshot) {
            if (snapshot != null) _changes.add(snapshot);
          },
          onError: _changes.addError,
          onDone: _changes.close,
        );
  }

  final StoreRef<String, Map<String, Object?>> _notes;
  final Database _db;
  final _changes = StreamController<List<NoteSummary>>.broadcast();
  late final StreamSubscription<List<NoteSummary>?> _subscription;
  var _records = <String, _SummaryRecord>{};
  Object? _generation;
  List<NoteSummary>? _snapshot;

  void listen(MultiStreamController<List<NoteSummary>> controller) {
    final subscription = _changes.stream.listen(
      controller.add,
      onError: controller.addError,
      onDone: controller.close,
    );
    controller.onCancel = subscription.cancel;
    // A write can finish before Sembast delivers its query notification.
    if (_changes.isClosed) return;
    if (_refresh() case final updated?) {
      _changes.add(updated);
    } else if (_snapshot case final snapshot?) {
      controller.add(snapshot);
    }
  }

  Note? readNote(String id) {
    final value = _notes.record(id).getSync(_db);
    return value == null || value['purged'] == true ? null : Note.fromStoredJson(value);
  }

  List<NoteSummary>? _refresh() {
    // Sembast replaces this cached list on every commit or IndexedDB import
    // that changes the store. A query notification can still be in flight.
    final rows = getClient(_db).getSembastStore(_notes).currentRecords;
    if (identical(rows, _generation)) return null;
    final records = <String, _SummaryRecord>{};
    final summaries = <NoteSummary>[];
    for (final row in rows) {
      final key = row.key as String;
      final previous = _records[key];
      late final NoteSummary summary;
      if (previous != null && identical(previous.row, row)) {
        summary = previous.summary;
      } else {
        final fields = row.rawValue as Map<String, Object?>;
        if (fields['purged'] == true) continue;
        final next = NoteSummary.fromJson(fields);
        summary = previous != null && next.sameFields(previous.summary) ? previous.summary : next;
      }
      records[key] = (row: row, summary: summary);
      summaries.add(summary);
    }
    _generation = rows;
    _records = records;
    if (listEquals(_snapshot, summaries)) return null;
    return _snapshot = List<NoteSummary>.unmodifiable(summaries);
  }

  Future<void> close() async {
    await _subscription.cancel();
    unawaited(_changes.close());
    _records.clear();
    _generation = null;
    _snapshot = null;
  }
}
