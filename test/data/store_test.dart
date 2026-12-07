import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_content.dart';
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
    expect(stored.updatedAt, 2000);

    clock.now = 3000;
    await store.updateDocument(note.id, noteDocumentFromLines(['Edited']));
    stored = (await store.note(note.id))!;
    expect(stored.editedAt, 3000);
    expect(stored.updatedAt, 3000);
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

  test('removing a folder moves its notes to the trash in Notes', () async {
    final folder = await store.createFolder('Work');
    final note = await store.createNote(folderId: folder.id);
    await store.removeFolder(folder.id);
    final moved = await store.note(note.id);
    expect(moved!.inTrash, isTrue);
    expect(moved.folderId, defaultFolderId);
    expect((await store.folders()).map((f) => f.name), ['Notes']);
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
