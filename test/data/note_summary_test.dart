import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';
// Hold Sembast's query notifications while a write commits.
// ignore: implementation_imports
import 'package:sembast/src/database_client_impl.dart' show getClient;

void main() {
  test('list scopes reuse unchanged notes and refresh after writes and resubscription', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('notes.db'));
    addTearDown(store.close);
    final folder = await store.createFolder('Work');
    final first = await store.createNote(
      folderId: folder.id,
      document: noteDocumentFromLines(['First', 'A preview #work']),
    );
    final second = await store.createNote(document: noteDocumentFromLines(['Second']));
    final initial = await store.watchNoteSummaries(folderId: folder.id).first;
    expect(initial.single.id, first.id);
    expect(initial.single.preview, 'A preview #work');

    final retitled = store.watchNoteSummaries().firstWhere(
      (notes) => notes.any((note) => note.title == 'Edited'),
    );
    await store.updateDocument(second.id, noteDocumentFromLines(['Edited']));
    expect((await retitled).singleWhere((note) => note.id == first.id), same(initial.single));
    expect((await store.watchNoteSummaries(tag: 'work').first).single, same(initial.single));

    final pinned = store.watchNoteSummaries(pinned: true).firstWhere((notes) => notes.isNotEmpty);
    await store.setPinned(first.id, true);
    expect((await pinned).single.id, first.id);

    final trash = store
        .watchNoteSummaries(trash: true, trashRootId: folder.id)
        .firstWhere((notes) => notes.isNotEmpty);
    await store.removeFolder(folder.id);
    expect((await trash).single.id, first.id);
    final counts = await store.watchNoteCounts().first;
    expect((counts.total, counts.pinned, counts.trash), (1, 0, 1));
    expect(counts.tags, isEmpty);

    final purged = store.watchNoteSummaries(trash: true).firstWhere((notes) => notes.isEmpty);
    await store.purgeFolder(folder.id);
    expect(await purged, isEmpty);
    expect(store.noteForListPreview(first.id), isNull);

    final created = await store.createNote();
    final latest = await store.watchNoteSummaries().first;
    expect(latest.map((note) => note.id), unorderedEquals([second.id, created.id]));
  });

  test('resubscription reads only committed rows, even before a query event', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('committed-notes.db');
    final store = await NotesStore.open(db);
    addTearDown(store.close);
    final note = await store.createNote(document: noteDocumentFromLines(['Original']));
    final initial = (await store.watchNoteSummaries().first).single;
    final row = stringMapStoreFactory.store('notes').record(note.id);
    final staged = Completer<void>();
    final release = Completer<void>();
    final rollback = db.transaction<void>((txn) async {
      await row.put(txn, {...note.toStoredJson(), 'title': 'Rolled back'});
      staged.complete();
      await release.future;
      throw StateError('roll back');
    });
    final rejected = expectLater(rollback, throwsStateError);
    await staged.future;
    try {
      expect((await store.watchNoteSummaries().first).single, same(initial));
    } finally {
      release.complete();
    }
    await rejected;

    final notifications = getClient(db).sembastDatabase.notificationLock;
    await notifications.synchronized(() async {
      await row.put(db, {...note.toStoredJson(), 'title': 'Committed'});
      expect((await store.watchNoteSummaries().first).single.title, 'Committed');
    });
  });

  test('a batch move publishes one list with live notes at the current destination', () async {
    var now = 1000;
    final db = await newDatabaseFactoryMemory().openDatabase('batch-move.db');
    final store = await NotesStore.open(db, now: () => now);
    addTearDown(store.close);
    final source = await store.createFolder('Source');
    final target = await store.createFolder('Target');
    final first = await store.createNote(folderId: source.id);
    final second = await store.createNote(folderId: source.id);
    final trashed = await store.createNote(folderId: source.id);
    now = 2000;
    await store.setPinned(first.id, true);
    await store.trashNote(trashed.id);
    await store.removeFolder(target.id);

    final stream = StreamIterator(store.watchNoteSummaries(folderId: source.id));
    addTearDown(stream.cancel);
    expect(await stream.moveNext(), isTrue);
    expect(stream.current.map((note) => note.id), unorderedEquals([first.id, second.id]));
    await store.moveNotes([first.id, 'missing', trashed.id, second.id], target.id);

    expect(await stream.moveNext(), isTrue);
    expect(stream.current, isEmpty);
    final movedFirst = (await store.note(first.id))!;
    final movedSecond = (await store.note(second.id))!;
    expect((movedFirst.folderId, movedSecond.folderId), (defaultFolderId, defaultFolderId));
    expect((movedFirst.updatedAt, movedSecond.updatedAt), (2001, 2000));
    expect((movedFirst.editedAt, movedSecond.editedAt), (first.editedAt, second.editedAt));
    expect((await store.note(trashed.id))!.folderId, source.id);
  });

  test('search summaries include stored and derived text and show locked titles only', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('summary-search.db');
    final store = await NotesStore.open(db);
    addTearDown(store.close);
    final note = await store.createNote(document: noteDocumentFromLines(['Title', 'Body text']));
    final row = stringMapStoreFactory.store('notes').record(note.id);
    final stored = {...note.toStoredJson(), 'plainText': 'Title\nOriginal imported text'};
    await row.put(db, stored);
    expect(
      (await store.watchNoteSummaries().first).single.searchText,
      'Title\nOriginal imported text',
    );
    expect((await store.search('IMPORTED TEXT')).single.id, note.id);

    final compact = {...stored, '_textFromDocument': true}..remove('plainText');
    await row.put(db, compact);
    expect((await store.watchNoteSummaries().first).single.searchText, 'Title\nBody text');
    expect((await store.search('body text')).single.id, note.id);

    await row.put(db, {...stored, 'lock': <String, Object?>{}});
    expect((await store.watchNoteSummaries().first).single.searchText, 'Title');
  });

  test('legacy rows retain their date and thumbnail while locked rows hide photos', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('legacy.db');
    final store = await NotesStore.open(db);
    addTearDown(store.close);
    final note = await store.createNote();
    const url = 'blob:example';
    Map<String, Object?> photo(String url) => {
      'document': {
        'children': [
          {
            'type': 'image',
            'data': {'url': url},
          },
        ],
      },
    };
    final json = note.toJson()
      ..remove('editedAt')
      ..['document'] = photo(url);
    final row = stringMapStoreFactory.store('notes').record(note.id);
    await row.put(db, json);

    final stream = StreamIterator(store.watchNoteSummaries());
    addTearDown(stream.cancel);
    expect(await stream.moveNext(), isTrue);
    final summary = stream.current.single;
    expect(summary.editedAt, note.updatedAt);
    expect(summary.thumbnail, url);
    expect(firstImage(store.noteForListPreview(note.id)!.document), url);

    const replacement = 'blob:replacement';
    json['document'] = photo(replacement);
    await row.put(db, json);
    expect(await stream.moveNext(), isTrue);
    expect(stream.current.single.thumbnail, replacement);
    expect(firstImage(store.noteForListPreview(note.id)!.document), replacement);

    await row.put(db, {...json, 'lock': <String, Object?>{}});
    expect(await stream.moveNext(), isTrue);
    expect(stream.current.single.locked, isTrue);
    expect(stream.current.single.thumbnail, isNull);
  });
}
