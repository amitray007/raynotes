import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/folder_tree.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/data/sync_record.dart';
import 'package:sembast/sembast_memory.dart';

class FakeClock {
  int now = 1000;
  int call() => now;
}

Future<NotesStore> openStore(FakeClock clock, [String name = 'test.db']) async =>
    NotesStore.open(await newDatabaseFactoryMemory().openDatabase(name), now: clock.call);

void main() {
  late FakeClock clock;
  late NotesStore store;

  setUp(() async {
    clock = FakeClock();
    store = await openStore(clock);
  });

  test('opens with the default Notes folder', () async {
    final folders = await store.folders();
    expect(folders.map((f) => f.id), [defaultFolderId]);
    expect(folders.single.name, 'Notes');
  });

  test('new notes inherit the math default and explicit note settings persist', () async {
    final existing = await store.createNote();
    await store.setDefaultMathResults(MathResults.insert);
    final note = await store.createNote();
    expect(note.mathResults, MathResults.insert);
    expect((await store.note(existing.id))?.mathResults, MathResults.suggest);

    await store.setNoteOptions(note.id, mathResults: MathResults.off);
    await store.setDefaultMathResults(MathResults.suggest);
    expect((await store.note(note.id))?.mathResults, MathResults.off);
    expect((await store.duplicateNote(note.id))?.mathResults, MathResults.off);
  });

  test('page background survives reload, duplication, sync, and clearing', () async {
    final old = await store.createNote();
    expect(old.pageBackground, PageBackground.none);
    clock.now += 1;
    await store.setNoteOptions(old.id, pageBackground: PageBackground.sage);
    final updated = (await store.note(old.id))!;
    expect(updated.pageBackground, PageBackground.sage);
    expect(updated.editedAt, old.editedAt);
    expect(updated.updatedAt, greaterThan(old.updatedAt));
    expect((await store.duplicateNote(old.id))?.pageBackground, PageBackground.sage);

    final remote = await openStore(clock, 'remote');
    await remote.applyRemote(await store.pendingChanges());
    expect((await remote.note(old.id))?.pageBackground, PageBackground.sage);
    await store.setNoteOptions(old.id, pageBackground: PageBackground.none);
    await remote.applyRemote(await store.pendingChanges());
    expect((await remote.note(old.id))?.pageBackground, PageBackground.none);
  });

  test('a stale editor cannot write plaintext beside a remote lock or into a tombstone', () async {
    final original = await store.createNote(document: noteDocumentFromLines(['Draft']));
    final remote = await openStore(clock, 'remote-editor-guard');
    await remote.applyRemote(await store.pendingChanges());
    final envelope = {'salt': 'remote', 'mac': 'sealed'};
    final lock = (await remote.saveLocked(original.id, envelope, 'Sealed'))!;
    await store.applyRemote(await remote.pendingChanges());
    final secret = noteDocumentFromLines(['Draft', 'Private edit #secret']);
    expect(await store.updateDocument(original.id, secret, expected: original), isNull);
    expect((await store.note(original.id))!.toJson(), lock.toJson());
    expect((await store.note(original.id))!.plainText, 'Sealed');

    await remote.purgeNote(original.id);
    await store.applyRemote(await remote.pendingChanges());
    expect(await store.updateDocument(original.id, secret, expected: original), isNull);
    expect(await store.saveLocked(original.id, envelope, 'Stale', expected: lock), isNull);
    final tombstone = (await store.note(original.id))!;
    expect(tombstone.purged, isTrue);
    expect(tombstone.document, isEmpty);
    expect(tombstone.tags, isEmpty);
  });

  test(
    'empty exit and stale saves cannot replace a newer document or edit a read-only note',
    () async {
      final original = await store.createNote();
      final remote = await openStore(clock, 'remote-empty-guard');
      await remote.applyRemote(await store.pendingChanges());
      final document = noteDocumentFromLines(['Remote edit']);
      await remote.updateDocument(original.id, document);
      await store.applyRemote(await remote.pendingChanges());
      expect(await store.discardEmptyNote(original), isNull);
      expect(
        await store.updateDocument(original.id, original.document, expected: original),
        isNull,
      );
      final current = (await store.note(original.id))!;
      expect(current.document, document);
      final readOnly = (await store.setNoteOptions(original.id, readOnly: true))!;
      expect(
        await store.updateDocument(original.id, original.document, expected: readOnly),
        isNull,
      );
      final stillEmpty = await store.createNote();
      expect((await store.discardEmptyNote(stillEmpty))?.purged, isTrue);
    },
  );

  test('discard respects a background-only or attachment-only note', () async {
    final note = await store.createNote();
    final styled = (await store.setNoteOptions(note.id, pageBackground: PageBackground.sage))!;
    expect(await store.discardEmptyNote(styled), isNull);
    final attachment = await store.createNote(
      document: {
        'document': {
          'type': 'page',
          'children': [
            {
              'type': attachmentBlockType,
              'data': NoteAttachment.fromBytes('file', [1]).toAttributes(),
            },
          ],
        },
      },
    );
    expect(await store.discardEmptyNote(attachment), isNull);
  });

  test('welcome seeds once across interrupted and completed setup', () async {
    final welcome = noteDocumentFromLines(['Welcome to Raynotes', 'Tips']);
    expect(await store.prepareWelcome(welcome), isTrue);
    expect(await store.prepareWelcome(welcome), isTrue);
    expect((await store.allNotes()).single.title, 'Welcome to Raynotes');
    await store.completeWelcome();
    expect(await store.welcomeNeeded(), isFalse);
    expect(await store.prepareWelcome(welcome), isFalse);
    expect(await store.allNotes(), hasLength(1));
  });

  test('welcome does not seed notes in an existing library', () async {
    final old = await store.createNote();
    expect(await store.prepareWelcome(noteDocumentFromLines(['Welcome'])), isFalse);
    expect((await store.allNotes()).single.id, old.id);
  });

  test('custom folders round-trip and legacy folders use the default appearance', () {
    const old = {'id': 'journal', 'name': 'Journal', 'createdAt': 1, 'updatedAt': 2};
    final legacy = Folder.fromJson(old);
    expect(legacy.parentId, isNull);
    expect(legacy.appearance.icon, isNull);
    expect(legacy.appearance.emoji, isNull);
    expect(legacy.appearance.color, isNull);
    expect(legacy.appearance.background, isFalse);

    final json = {
      ...old,
      'removed': false,
      'parentId': 'notes',
      'icon': 'star',
      'color': 'purple',
      'background': true,
    };
    final customized = Folder.fromJson(json);
    expect(customized.toJson(), json);
    expect(customized.appearance.color, FolderColor.purple);
    expect(Folder.fromJson({...json, 'icon': null, 'emoji': '🌱'}).toJson()['emoji'], '🌱');
  });

  test(
    'moves preserve descendants and reject self, descendants, and missing destinations',
    () async {
      final work = await store.createFolder('Work');
      final team = await store.createFolder('Team', parentId: work.id);
      final draft = await store.createFolder('Draft', parentId: team.id);

      expect(await store.moveFolder(work.id, work.id), isFalse);
      expect(await store.moveFolder(work.id, draft.id), isFalse);
      expect(await store.moveFolder(work.id, 'missing'), isFalse);
      expect(await store.moveFolder(defaultFolderId, work.id), isFalse);
      expect(await store.moveFolder(work.id, defaultFolderId), isTrue);
      expect((await store.folder(work.id))?.parentId, defaultFolderId);
      expect((await store.folder(team.id))?.parentId, work.id);
      expect((await store.folder(draft.id))?.parentId, team.id);

      final tree = FolderTree(await store.folders());
      expect(tree.rows().map((row) => row.depth), [0, 1, 2, 3]);
      expect(tree.rows(collapsed: {work.id}).map((row) => row.folder.id), [
        defaultFolderId,
        work.id,
      ]);
      expect(await store.moveFolder(work.id, null), isTrue);
      expect((await store.folder(work.id))?.parentId, isNull);
    },
  );

  test('the outline can display missing parents and cycles from concurrent offline moves', () {
    const one = Folder(id: 'a', name: 'A', createdAt: 1, updatedAt: 1, parentId: 'b');
    const two = Folder(id: 'b', name: 'B', createdAt: 1, updatedAt: 1, parentId: 'a');
    const three = Folder(id: 'c', name: 'C', createdAt: 1, updatedAt: 1, parentId: 'missing');
    final tree = FolderTree([two, one, three]);
    expect(tree.rows().map((row) => (row.folder.id, row.depth)), [('a', 0), ('b', 1), ('c', 0)]);
    expect(tree.subtreeIds('a'), {'a', 'b'});
    expect(tree.canMove('c', 'b'), isFalse);
    expect(tree.canMove('a', null), isTrue);
  });

  test('editing a note derives its text and marks it pending', () async {
    final note = await store.createNote();
    clock.now = 2000;
    final updated = await store.updateDocument(
      note.id,
      noteDocumentFromLines(['Trip', 'Pack #travel bags']),
    );
    expect(updated!.title, 'Trip');
    expect(updated.preview, 'Pack #travel bags');
    expect(updated.tags, ['travel']);
    expect(updated.updatedAt, 2000);
    final pending = await store.pendingChanges();
    expect(pending.map((r) => r.key), contains(SyncKey(SyncKind.note, note.id)));
  });

  test('pin, move and trash keep Date Edited; a content save moves it', () async {
    final note = await store.createNote();
    final folder = await store.createFolder('Work');
    clock.now = 2000;
    await store.setPinned(note.id, true);
    await store.moveNote(note.id, folder.id);
    var stored = (await store.note(note.id))!;
    expect(stored.editedAt, 1000);
    // Pin and move share a clock tick but must be separate sync versions.
    expect(stored.updatedAt, 2001);

    clock.now = 3000;
    await store.updateDocument(note.id, noteDocumentFromLines(['Edited']));
    stored = (await store.note(note.id))!;
    expect(stored.editedAt, 3000);
    expect(stored.updatedAt, 3000);
  });

  test('locking from a snapshot preserves a concurrent edit in the same millisecond', () async {
    final original = await store.createNote(document: noteDocumentFromLines(['Original']));
    await store.updateDocument(original.id, noteDocumentFromLines(['Latest']));
    final saved = await store.saveLocked(
      original.id,
      const {'data': 'sealed'},
      original.title,
      edited: false,
      expected: original,
    );
    expect(saved, isNull);
    final latest = (await store.note(original.id))!;
    expect(latest.title, 'Latest');
    expect(latest.locked, isFalse);
  });

  test('a record without editedAt falls back to updatedAt', () async {
    final json = (await store.createNote()).toJson()
      ..remove('editedAt')
      ..['updatedAt'] = 4000;
    expect(Note.fromJson(json).editedAt, 4000);
  });

  test('duplicateNote copies the content under the same title, unpinned', () async {
    final note = await store.createNote(document: noteDocumentFromLines(['Trip', 'Pack bags']));
    await store.setPinned(note.id, true);
    clock.now = 2000;
    final copy = (await store.duplicateNote(note.id))!;
    expect(copy.id, isNot(note.id));
    expect(copy.title, 'Trip');
    expect(copy.preview, 'Pack bags');
    expect(copy.pinned, isFalse);
    expect(copy.editedAt, 2000);
    expect(await store.watchNotes().first, hasLength(2));
  });

  test('trash, restore and purge', () async {
    final note = await store.createNote();
    await store.trashNote(note.id);
    expect((await store.note(note.id))!.inTrash, isTrue);
    expect(await store.watchNotes().first, isEmpty);
    expect(await store.watchNotes(trash: true).first, hasLength(1));

    await store.restoreNote(note.id);
    expect((await store.note(note.id))!.visible, isTrue);

    await store.trashNote(note.id);
    await store.emptyTrash();
    final purged = await store.note(note.id);
    expect(purged!.purged, isTrue);
    expect(purged.document, isEmpty);
    expect(await store.watchNotes(trash: true).first, isEmpty);
  });

  test('only notes in the trash for 30 days are purged', () async {
    final old = await store.createNote();
    await store.trashNote(old.id);
    clock.now += const Duration(days: 20).inMilliseconds;
    final recent = await store.createNote();
    await store.trashNote(recent.id);
    clock.now += const Duration(days: 11).inMilliseconds;
    await store.purgeExpiredTrash();
    expect((await store.note(old.id))!.purged, isTrue);
    expect((await store.note(recent.id))!.inTrash, isTrue);
  });

  test('a folder removed on another device sends its notes here to the trash', () async {
    final folder = await store.createFolder('Shared');
    final note = await store.createNote(folderId: folder.id);
    clock.now = 9000;
    final removed = folder.copyWith(removed: true, updatedAt: 9000).toJson();
    await store.applyRemote([
      SyncRecord(key: SyncKey(SyncKind.folder, folder.id), updatedAt: 9000, data: removed),
    ]);
    final moved = await store.note(note.id);
    expect(moved!.inTrash, isTrue);
    expect(moved.folderId, defaultFolderId);
    expect(moved.updatedAt, 9000);
  });

  test('markAllPending queues every record', () async {
    final note = await store.createNote();
    for (final r in await store.pendingChanges()) {
      await store.markSynced(r.key, r.updatedAt);
    }
    expect(await store.pendingChanges(), isEmpty);
    await store.markAllPending();
    final keys = (await store.pendingChanges()).map((r) => r.key);
    expect(
      keys,
      containsAll([
        SyncKey(SyncKind.note, note.id),
        const SyncKey(SyncKind.folder, defaultFolderId),
      ]),
    );
  });

  test('a deleted folder keeps its own notes until recovery', () async {
    final folder = await store.createFolder('Work');
    final note = await store.createNote(folderId: folder.id);
    await store.removeFolder(folder.id);
    final moved = await store.note(note.id);
    expect(moved!.inTrash, isTrue);
    expect(moved.folderId, folder.id);
    expect((await store.folder(folder.id))!.inTrash, isTrue);
    await store.restoreNote(note.id);
    expect((await store.note(note.id))!.folderId, defaultFolderId);
    expect((await store.folders()).map((f) => f.name), ['Notes']);
  });

  test('removing a subtree trashes its notes, keeping existing trash dates and siblings', () async {
    final parent = await store.createFolder(
      'Work',
      parentId: defaultFolderId,
      appearance: const FolderAppearance(emoji: '🌱'),
    );
    final child = await store.createFolder('Team', parentId: parent.id);
    final grandchild = await store.createFolder('Drafts', parentId: child.id);
    final sibling = await store.createFolder('Personal');
    final parentNote = await store.createNote(folderId: parent.id);
    final childNote = await store.createNote(folderId: child.id);
    final oldTrash = await store.createNote(folderId: grandchild.id);
    final unrelated = await store.createNote(folderId: sibling.id);
    await store.trashNote(oldTrash.id);

    expect((await store.watchNotes(folderId: parent.id).first).map((note) => note.id), [
      parentNote.id,
    ]);
    clock.now = 9000;
    await store.removeFolder(parent.id);
    expect((await store.folders()).map((f) => f.id), [defaultFolderId, sibling.id]);
    expect((await store.note(unrelated.id))!.visible, isTrue);
    final trash = await store.watchNotes(trash: true).first;
    expect(
      trash.map((note) => note.id),
      unorderedEquals([parentNote.id, childNote.id, oldTrash.id]),
    );
    expect(trash.map((note) => note.folderId).toSet(), {parent.id, child.id, grandchild.id});
    expect((await store.note(oldTrash.id))!.deletedAt, 1000);
    expect(
      (await store.pendingChanges())
          .where((r) => r.key.kind == SyncKind.folder && r.data['deletedAt'] == 9000)
          .map((r) => r.key.id),
      unorderedEquals([parent.id, child.id, grandchild.id]),
    );
    await store.restoreFolder(parent.id);
    expect((await store.folder(parent.id))!.appearance.emoji, '🌱');
    expect((await store.folder(parent.id))!.parentId, defaultFolderId);
    expect((await store.folder(child.id))!.parentId, parent.id);
    expect((await store.folder(grandchild.id))!.parentId, child.id);
    expect((await store.watchNotes(folderId: parent.id).first).single.id, parentNote.id);
    expect((await store.watchNotes(folderId: child.id).first).single.id, childNote.id);
    expect((await store.watchNotes(trash: true).first).single.id, oldTrash.id);
  });

  test('a synced note arriving after its folder tombstone also goes to the trash', () async {
    final folder = await store.createFolder('Work');
    final note = await store.createNote();
    await store.removeFolder(folder.id);
    await store.purgeFolder(folder.id);
    final remoteNote = note.copyWith(folderId: folder.id, updatedAt: 4000);
    await store.applyRemote([
      SyncRecord(
        key: SyncKey(SyncKind.note, note.id),
        updatedAt: remoteNote.updatedAt,
        data: remoteNote.toJson(),
      ),
    ]);
    final trashed = (await store.note(note.id))!;
    expect(trashed.inTrash, isTrue);
    expect(trashed.folderId, defaultFolderId);
    expect(trashed.updatedAt, greaterThan(remoteNote.updatedAt));
  });

  test('an offline note outlives its deleted folder on both devices', () async {
    final otherClock = FakeClock();
    final other = await openStore(otherClock, 'other.db');
    final folder = await store.createFolder('Field notes');
    final original = await store.createNote(folderId: folder.id);
    await other.applyRemote(await store.pendingChanges());

    await store.removeFolder(folder.id);
    final folderDeletedAt = clock.now;
    final day = const Duration(days: 1).inMilliseconds;
    clock.now += 29 * day;
    otherClock.now = clock.now - day;
    final offline = await other.createNote(
      folderId: folder.id,
      document: noteDocumentFromLines(['Keep this offline work']),
    );
    await other.setPinned(offline.id, true);

    await store.applyRemote(await other.pendingChanges());
    final trashedAt = clock.now;
    final trashed = (await store.note(offline.id))!;
    expect(trashed.trashRootId, folder.id);
    expect(trashed.deletedAt, trashedAt);
    expect(trashed.deletedAt, greaterThan(offline.editedAt));
    await other.applyRemote(await store.pendingChanges());

    clock.now = otherClock.now = folderDeletedAt + trashRetention.inMilliseconds;
    await store.purgeExpiredTrash();
    final changes = await store.pendingChanges();
    // Pull the folder tombstone before the detached note record arrives.
    await other.applyRemote(changes.where((record) => record.key.kind == SyncKind.folder));
    for (final device in [store, other]) {
      expect((await device.folder(folder.id))!.removed, isTrue);
      final retained = (await device.note(offline.id))!;
      expect(retained.inTrash, isTrue);
      expect(retained.trashRootId, isNull);
      expect(retained.title, 'Keep this offline work');
      expect(retained.pinned, isTrue);
      expect(retained.deletedAt, trashedAt);
    }
    await other.applyRemote(changes);
    expect((await other.note(original.id))!.purged, isTrue);

    clock.now = otherClock.now = trashedAt + trashRetention.inMilliseconds - 1;
    await store.purgeExpiredTrash();
    await other.purgeExpiredTrash();
    expect((await store.note(offline.id))!.inTrash, isTrue);
    expect((await other.note(offline.id))!.inTrash, isTrue);
    clock.now = otherClock.now = clock.now + 1;
    await store.purgeExpiredTrash();
    await other.purgeExpiredTrash();
    expect((await store.note(offline.id))!.purged, isTrue);
    expect((await other.note(offline.id))!.purged, isTrue);
  });

  test('an offline edit from a faster clock sets a floor on its trash date', () async {
    final otherClock = FakeClock()..now = clock.now + const Duration(hours: 1).inMilliseconds;
    final other = await openStore(otherClock, 'fast-clock.db');
    final folder = await store.createFolder('Field notes');
    await other.applyRemote(await store.pendingChanges());
    await store.removeFolder(folder.id);

    final note = await other.createNote(folderId: folder.id);
    await store.applyRemote(await other.pendingChanges());
    expect((await store.note(note.id))!.deletedAt, note.editedAt);
  });

  test('independently deleted subfolder recovers at root after its parent is purged', () async {
    final parent = await store.createFolder('Parent');
    final child = await store.createFolder('Child', parentId: parent.id);
    final note = await store.createNote(folderId: child.id);
    await store.removeFolder(child.id);
    await store.removeFolder(parent.id);
    await store.purgeFolder(parent.id);
    expect((await store.folder(parent.id))!.removed, isTrue);
    expect((await store.folder(child.id))!.inTrash, isTrue);
    await store.restoreFolder(child.id);
    expect((await store.folder(child.id))!.parentId, isNull);
    expect((await store.watchNotes(folderId: child.id).first).single.id, note.id);
  });

  test('the 30-day boundary purges a folder and its contents, including subfolders', () async {
    final expired = await store.createFolder('Expired');
    final child = await store.createFolder('Child', parentId: expired.id);
    final note = await store.createNote(folderId: child.id);
    await store.removeFolder(expired.id);
    clock.now += trashRetention.inMilliseconds - 1;
    await store.purgeExpiredTrash();
    expect((await store.folder(expired.id))!.inTrash, isTrue);
    final recent = await store.createFolder('Recent');
    await store.removeFolder(recent.id);
    clock.now++;
    await store.purgeExpiredTrash();
    expect((await store.folder(expired.id))!.removed, isTrue);
    expect((await store.folder(child.id))!.removed, isTrue);
    expect((await store.note(note.id))!.purged, isTrue);
    expect((await store.folder(recent.id))!.inTrash, isTrue);
    await store.emptyTrash();
    expect((await store.folder(recent.id))!.removed, isTrue);
  });

  test('the default folder cannot be removed', () async {
    await store.removeFolder(defaultFolderId);
    expect(await store.folders(), hasLength(1));
  });

  test('search matches note text case-insensitively', () async {
    await store.createNote(document: noteDocumentFromLines(['Shopping', 'Oat Milk']));
    await store.createNote(document: noteDocumentFromLines(['Ideas']));
    final results = await store.search('milk');
    expect(results.map((n) => n.title), ['Shopping']);
  });

  test('a remote record applies only when it is newer', () async {
    final note = await store.createNote(document: noteDocumentFromLines(['Local']));
    final older = note.copyWith(title: 'Older', updatedAt: 500).toJson();
    final newer = note.copyWith(title: 'Newer', updatedAt: 5000).toJson();
    final key = SyncKey(SyncKind.note, note.id);

    expect(await store.applyRemote([SyncRecord(key: key, updatedAt: 500, data: older)]), 0);
    expect((await store.note(note.id))!.title, 'Local');

    expect(await store.applyRemote([SyncRecord(key: key, updatedAt: 5000, data: newer)]), 1);
    expect((await store.note(note.id))!.title, 'Newer');
    expect(
      await store.pendingChanges(),
      isNot(contains(predicate<SyncRecord>((r) => r.key == key))),
    );
  });

  test('markSynced keeps a change made after the push', () async {
    final note = await store.createNote();
    final key = SyncKey(SyncKind.note, note.id);
    clock.now = 3000;
    await store.updateDocument(note.id, noteDocumentFromLines(['Edited after push']));
    await store.markSynced(key, note.updatedAt);
    expect((await store.pendingChanges()).map((r) => r.key), contains(key));
    await store.markSynced(key, 3000);
    expect((await store.pendingChanges()).map((r) => r.key), isNot(contains(key)));
  });
}
