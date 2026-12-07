import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:sembast/sembast.dart';
import 'package:uuid/uuid.dart';

import 'folder_tree.dart';
import 'models.dart';
import 'note_content.dart';
import 'sync_record.dart';

/// Every device creates the default folder with this id, so sync never
/// duplicates it.
const defaultFolderId = 'notes';
const notePasswordCheckKey = 'lock.passwordCheck';
const trashRetention = Duration(days: 30);

typedef NoteCounts = ({
  int total,
  int pinned,
  int trash,
  Map<String, int> byFolder,
  List<String> tags,
});

typedef Clock = int Function();
int systemClock() => DateTime.now().millisecondsSinceEpoch;

/// Local, offline-first storage for folders and notes. Every local change is
/// recorded as pending until the sync engine confirms it.
class NotesStore {
  NotesStore._(this._db, this._now);

  static Future<NotesStore> open(Database db, {Clock now = systemClock}) async {
    final store = NotesStore._(db, now);
    await store._ensureDefaultFolder();
    return store;
  }

  final Database _db;
  final Clock _now;
  final _folders = stringMapStoreFactory.store('folders');
  final _notes = stringMapStoreFactory.store('notes');
  final _pending = StoreRef<String, int>('pending');
  final _meta = StoreRef<String, Object?>('meta');
  final _uuid = const Uuid();

  // Folders

  Stream<List<Folder>> watchFolders({bool includeTrash = false}) => _folders
      .query(
        finder: Finder(
          filter: Filter.and([
            Filter.notEquals('removed', true),
            if (!includeTrash) Filter.isNull('deletedAt'),
          ]),
        ),
      )
      .onSnapshots(_db)
      .map((rows) => _sortFolders(rows.map((r) => Folder.fromJson(r.value))));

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
      await _trashWithFolder(Note.fromJson(row.value), id, now, txn);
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
      final note = Note.fromJson(row.value);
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
      .map((rows) => rows.map((row) => Note.fromJson(row.value)).toList());

  /// Keeps the Folders screen independent of note documents and body edits.
  Stream<NoteCounts> watchNoteCounts() => _notes
      .query(finder: Finder(filter: Filter.notEquals('purged', true)))
      .onSnapshots(_db)
      .map((rows) {
        var total = 0;
        var pinned = 0;
        var trash = 0;
        final byFolder = <String, int>{};
        final tags = <String>{};
        for (final row in rows) {
          final json = row.value;
          if (json['deletedAt'] != null) {
            trash++;
            continue;
          }
          total++;
          if (json['pinned'] == true) pinned++;
          final folderId = json['folderId'] as String;
          byFolder[folderId] = (byFolder[folderId] ?? 0) + 1;
          tags.addAll((json['tags'] as List?)?.cast<String>() ?? const []);
        }
        return (
          total: total,
          pinned: pinned,
          trash: trash,
          byFolder: byFolder,
          tags: tags.toList()..sort(),
        );
      })
      .distinct(
        (before, after) =>
            before.total == after.total &&
            before.pinned == after.pinned &&
            before.trash == after.trash &&
            mapEquals(before.byFolder, after.byFolder) &&
            listEquals(before.tags, after.tags),
      );

  Stream<List<String>> watchTags() =>
      watchNotes().map((notes) => (notes.expand((n) => n.tags).toSet().toList()..sort()));

  Stream<Note?> watchNote(String id) =>
      _notes.record(id).onSnapshot(_db).map((r) => r == null ? null : Note.fromJson(r.value));

  Future<Note?> note(String id) async {
    final json = await _notes.record(id).get(_db);
    return json == null ? null : Note.fromJson(json);
  }

  Future<Note> createNote({String folderId = defaultFolderId, Map<String, Object?>? document}) =>
      _db.transaction((txn) async {
        final now = _now();
        final doc = document ?? emptyNoteDocument();
        final text = readNoteText(doc);
        final note = Note(
          id: _uuid.v4(),
          folderId: await _liveDestination(folderId, txn),
          document: doc,
          title: text.title,
          preview: text.preview,
          plainText: text.plainText,
          tags: text.tags,
          createdAt: now,
          updatedAt: now,
          editedAt: now,
        );
        await _putNote(note, txn);
        return note;
      });

  /// Copies a note into its folder under the same title, as Notes does.
  Future<Note?> duplicateNote(String id) async {
    final source = await note(id);
    if (source == null || !source.visible) return null;
    final now = _now();
    final copy = source.copyWith(updatedAt: now, editedAt: now, pinned: false);
    final created = Note(
      id: _uuid.v4(),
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
    );
    await _putNote(created);
    return created;
  }

  Future<Note?> updateDocument(String id, Map<String, Object?> document) =>
      _editContent(id, (note) => _withDocument(note, document));

  /// Appends an external edit against the latest record, including its current permissions.
  Future<Note?> editWritableDocument(
    String id,
    Map<String, Object?> Function(Map<String, Object?>) edit,
  ) => _update(id, (note) {
    if (!note.visible || note.locked || note.readOnly) return null;
    return _withDocument(note, edit(note.document));
  }, edited: true);

  Note _withDocument(Note note, Map<String, Object?> document) {
    final text = readNoteText(document);
    return note.copyWith(
      document: document,
      title: text.title,
      preview: text.preview,
      plainText: text.plainText,
      tags: text.tags,
    );
  }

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
  }) => _update(
    id,
    edited: edited,
    where: (note) {
      if (expectedLock != null && !sameNoteLockKey(expectedLock, note.lock)) return false;
      if (expected == null) return true;
      return note.visible &&
          !note.locked &&
          note.updatedAt == expected.updatedAt &&
          note.title == expected.title &&
          jsonEncode(note.document) == jsonEncode(expected.document);
    },
    (note) => note.copyWith(
      lock: () => lock,
      document: noteDocumentFromLines([title]),
      title: title,
      preview: '',
      plainText: title,
      tags: const [],
    ),
  );

  /// Removes the lock and stores [document] in the clear again.
  Future<Note?> removeLock(String id, Map<String, Object?> document, {bool edited = true}) =>
      _update(id, edited: edited, (note) {
        final text = readNoteText(document);
        return note.copyWith(
          lock: () => null,
          document: document,
          title: text.title,
          preview: text.preview,
          plainText: text.plainText,
          tags: text.tags,
        );
      });

  Future<List<Note>> lockedNotes() => _notesWhere(_db, (n) => n.locked && !n.purged);

  /// Any locked note, to check the notes password against.
  Future<Note?> anyLockedNote() async => (await lockedNotes()).firstOrNull;

  /// Swaps the envelopes of locked notes, keyed by note id, in one transaction.
  /// A password change is not an edit: titles and Date Edited stay.
  Future<void> replaceLocks(
    Map<String, Map<String, Object?>> envelopes, {
    Map<String, Object?>? passwordCheck,
  }) => _db.transaction((txn) async {
    if (passwordCheck != null) await _meta.record(notePasswordCheckKey).put(txn, passwordCheck);
    final now = _now();
    for (final entry in envelopes.entries) {
      final json = await _notes.record(entry.key).get(txn);
      if (json == null) continue;
      await _putNote(Note.fromJson(json).copyWith(lock: () => entry.value, updatedAt: now), txn);
    }
  });

  /// Note Options. Not a content edit, so Date Edited stays.
  Future<Note?> setNoteOptions(
    String id, {
    bool? readOnly,
    NoteTextSize? textSize,
    NoteFont? font,
    AttachmentView? attachmentView,
    MathResults? mathResults,
  }) => _update(
    id,
    (n) => n.copyWith(
      readOnly: readOnly,
      textSize: textSize,
      font: font,
      attachmentView: attachmentView,
      mathResults: mathResults,
    ),
  );

  Future<void> setPinned(String id, bool pinned) => _update(id, (n) => n.copyWith(pinned: pinned));

  Future<void> moveNote(String id, String folderId) => _db.transaction((txn) async {
    final json = await _notes.record(id).get(txn);
    if (json == null) return;
    final note = Note.fromJson(json);
    if (!note.visible) return;
    await _putNote(
      note.copyWith(
        folderId: await _liveDestination(folderId, txn),
        updatedAt: _nextVersion(_now(), note.updatedAt),
      ),
      txn,
    );
  });

  Future<String> _liveDestination(String folderId, DatabaseClient txn) async {
    if (folderId == defaultFolderId) return folderId;
    final folder = await _folders.record(folderId).get(txn);
    return folder != null && Folder.fromJson(folder).visible ? folderId : defaultFolderId;
  }

  Future<void> trashNote(String id) =>
      _update(id, (n) => n.copyWith(deletedAt: () => _now(), pinned: false));

  Future<void> restoreNote(String id) => _db.transaction((txn) async {
    final json = await _notes.record(id).get(txn);
    if (json == null) return;
    final note = Note.fromJson(json);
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

  Future<void> purgeExpiredTrash() => _db.transaction(
    (txn) => _purgeTrash(
      txn,
      Filter.lessThanOrEquals('deletedAt', _now() - trashRetention.inMilliseconds),
      keepEditsAfter: _now() - trashRetention.inMilliseconds,
    ),
  );

  Future<void> _purgeTrash(DatabaseClient txn, Filter match, {int? keepEditsAfter}) async {
    final filter = Filter.and([Filter.notNull('deletedAt'), match]);
    final removed = await _purgeFolders(txn, filter);
    final now = _now();
    for (final row in await _notes.find(
      txn,
      finder: Finder(filter: Filter.and([filter, Filter.notEquals('purged', true)])),
    )) {
      final note = Note.fromJson(row.value);
      if (keepEditsAfter != null && note.editedAt > keepEditsAfter) continue;
      await _putNote(_purgedNote(note).copyWith(updatedAt: _nextVersion(now, note.updatedAt)), txn);
    }
    await _separateTrashNotes(txn, removed);
  }

  Future<List<String>> _purgeFolders(DatabaseClient txn, Filter filter) async {
    final now = _now();
    final removed = <String>[];
    for (final row in await _folders.find(
      txn,
      finder: Finder(filter: Filter.and([filter, Filter.notEquals('removed', true)])),
    )) {
      final folder = Folder.fromJson(row.value);
      removed.add(folder.id);
      await _putFolder(
        folder.copyWith(
          removed: true,
          deletedAt: () => null,
          trashRootId: () => null,
          updatedAt: _nextVersion(now, folder.updatedAt),
        ),
        txn,
      );
    }
    return removed;
  }

  Future<void> _separateTrashNotes(DatabaseClient txn, List<String> roots) async {
    if (roots.isEmpty) return;
    for (final row in await _notes.find(
      txn,
      finder: Finder(
        filter: Filter.and([Filter.inList('trashRootId', roots), Filter.notEquals('purged', true)]),
      ),
    )) {
      final note = Note.fromJson(row.value);
      // The folder tombstone already syncs this change. Keep the note version
      // so an explicit note tombstone can still apply when it arrives.
      await _notes.record(note.id).put(txn, _standaloneTrashNote(note).toJson());
    }
  }

  Note _standaloneTrashNote(Note note) {
    final now = _now();
    return note.copyWith(
      folderId: defaultFolderId,
      trashRootId: () => null,
      deletedAt: () => max(note.deletedAt ?? now, note.editedAt),
      pinned: false,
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
    return _notesWhere(_db, (n) => n.visible && n.plainText.toLowerCase().contains(needle));
  }

  // Backup

  /// Every folder, removed ones included, for a backup.
  Future<List<Folder>> allFolders() async =>
      (await _folders.find(_db)).map((r) => Folder.fromJson(r.value)).toList();

  /// Every note that still holds content, Recently Deleted included.
  Future<List<Note>> allNotes() => _notesWhere(_db, (n) => !n.purged);

  /// The meta entries whose key starts with [prefix], such as the `pref.` settings.
  Future<Map<String, Object?>> metaEntries(String prefix) async => {
    for (final r in await _meta.find(
      _db,
      finder: Finder(filter: Filter.custom((r) => (r.key as String).startsWith(prefix))),
    ))
      r.key: r.value,
  };

  /// Adds records from a backup. For an id the store already holds, the newer
  /// `updatedAt` wins. Imported records become pending, so sync sends them.
  /// Settings fill only the keys not set yet. Returns how many records changed.
  Future<int> mergeBackup({
    required Iterable<Folder> folders,
    required Iterable<Note> notes,
    Map<String, Object?> settings = const {},
  }) async {
    var changed = 0;
    await _db.transaction((txn) async {
      for (final folder in folders) {
        final local = await _folders.record(folder.id).get(txn);
        if (local != null && (local['updatedAt'] as int) >= folder.updatedAt) continue;
        await _putFolder(folder, txn);
        changed++;
      }
      for (final note in notes) {
        final local = await _notes.record(note.id).get(txn);
        if (local != null && (local['updatedAt'] as int) >= note.updatedAt) continue;
        await _putNote(note, txn);
        changed++;
      }
      for (final entry in settings.entries) {
        if (await _meta.record(entry.key).exists(txn)) continue;
        await _meta.record(entry.key).put(txn, entry.value);
      }
    });
    return changed;
  }

  // Settings and sync state

  Future<T?> readMeta<T>(String key) async => await _meta.record(key).get(_db) as T?;

  Stream<Map<String, Object?>> watchMetaEntries(List<String> keys) => _meta
      .query(finder: Finder(filter: Filter.inList(Field.key, keys)))
      .onSnapshots(_db)
      .map((rows) => {for (final row in rows) row.key: row.value});

  Future<void> writeMeta(String key, Object? value) => _meta.record(key).put(_db, value);

  Future<void> deleteMeta(String key) => _meta.record(key).delete(_db);

  Stream<T?> watchMeta<T>(String key) =>
      _meta.record(key).onSnapshot(_db).map((r) => r?.value as T?);

  /// Local changes not yet confirmed by the sync backend.
  Future<List<SyncRecord>> pendingChanges() async {
    final records = <SyncRecord>[];
    for (final entry in await _pending.find(_db)) {
      final key = SyncKey.parse(entry.key);
      final json = key.kind == SyncKind.note
          ? await _notes.record(key.id).get(_db)
          : await _folders.record(key.id).get(_db);
      if (json != null) {
        records.add(SyncRecord(key: key, updatedAt: json['updatedAt'] as int, data: json));
      }
    }
    return records;
  }

  /// Marks every record pending, for a first sync with a new server.
  Future<void> markAllPending() async {
    await _db.transaction((txn) async {
      for (final r in await _notes.find(txn)) {
        await _pending
            .record(SyncKey(SyncKind.note, r.key).toString())
            .put(txn, r.value['updatedAt'] as int);
      }
      for (final r in await _folders.find(txn)) {
        await _pending
            .record(SyncKey(SyncKind.folder, r.key).toString())
            .put(txn, r.value['updatedAt'] as int);
      }
    });
  }

  /// Clears a pending change unless the record changed again after [updatedAt].
  Future<void> markSynced(SyncKey key, int updatedAt) async {
    await _db.transaction((txn) async {
      final pendingAt = await _pending.record(key.toString()).get(txn);
      if (pendingAt != null && pendingAt <= updatedAt) {
        await _pending.record(key.toString()).delete(txn);
      }
    });
  }

  /// Applies records from another device. The newer `updatedAt` wins; a local
  /// change that is newer stays pending and reaches the server on the next push.
  Future<int> applyRemote(
    Iterable<SyncRecord> records, {
    ChangedFolders? reconcileAfterPull,
  }) async {
    var applied = 0;
    final affected = reconcileAfterPull ?? ChangedFolders();
    await _db.transaction((txn) async {
      for (final record in records) {
        // Keep ids even on a replay after a pull was interrupted between pages.
        affected.include(record);
        final store = record.key.kind == SyncKind.note ? _notes : _folders;
        final local = await store.record(record.key.id).get(txn);
        final localAt = local?['updatedAt'] as int?;
        if (localAt != null && localAt >= record.updatedAt) continue;
        await store.record(record.key.id).put(txn, record.data);
        await _pending.record(record.key.toString()).delete(txn);
        applied++;
      }
      if (reconcileAfterPull == null) await _reconcileFolders(affected, txn);
    });
    return applied;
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
      final note = Note.fromJson(row.value);
      final folder = unavailable[note.folderId]!;
      if (folder.removed) {
        if (note.visible) {
          final moved = _standaloneTrashNote(note);
          await _putNote(moved.copyWith(updatedAt: _nextVersion(_now(), note.updatedAt)), txn);
        } else {
          await _notes.record(note.id).put(txn, _standaloneTrashNote(note).toJson());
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

  /// A content save: moves the edit time along with the sync version.
  Future<Note?> _editContent(String id, Note Function(Note) change) =>
      _update(id, change, edited: true);

  Future<Note?> _update(
    String id,
    Note? Function(Note) change, {
    bool edited = false,
    bool Function(Note)? where,
  }) async {
    Note? updated;
    await _db.transaction((txn) async {
      final json = await _notes.record(id).get(txn);
      if (json == null) return;
      final note = Note.fromJson(json);
      if (where != null && !where(note)) return;
      final now = _now();
      final changed = change(note);
      if (changed == null) return;
      updated = changed.copyWith(
        updatedAt: _nextVersion(now, note.updatedAt),
        editedAt: edited ? now : null,
      );
      await _putNote(updated!, txn);
    });
    return updated;
  }

  Future<void> _putNote(Note note, [DatabaseClient? client]) async {
    final db = client ?? _db;
    await _notes.record(note.id).put(db, note.toJson());
    await _pending.record(SyncKey(SyncKind.note, note.id).toString()).put(db, note.updatedAt);
  }

  Future<void> _putFolder(Folder folder, [DatabaseClient? client]) async {
    final db = client ?? _db;
    await _folders.record(folder.id).put(db, folder.toJson());
    await _pending.record(SyncKey(SyncKind.folder, folder.id).toString()).put(db, folder.updatedAt);
  }

  Future<List<Note>> _notesWhere(DatabaseClient client, bool Function(Note) test) async =>
      (await _notes.find(client)).map((r) => Note.fromJson(r.value)).where(test).toList();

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
