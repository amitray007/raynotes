import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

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
