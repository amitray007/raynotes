import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/platform/share_payload.dart';
import 'package:raynotes/platform/widget_snapshot.dart';
import 'package:sembast/sembast_memory.dart';

import '../support/test_blobs.dart';

void main() {
  test('Android share stores incoming photo bytes', () async {
    final bytes = Uint8List.fromList([11, 22, 33]);
    final blobs = await openTestBlobs();
    final blocks = await shareBlocks({
      'images': [bytes],
    }, binaries: BinaryResolver(store: Future.value(blobs)));
    await expectWrittenBinary((blocks.first['data'] as Map)['url'] as String, blobs, bytes);
  });

  test('Android share rejects oversized photo bytes before writing any blobs', () async {
    final blobs = await openTestBlobs();
    final binaries = BinaryResolver(store: Future.value(blobs));
    await expectLater(
      shareBlocks({
        'images': [
          Uint8List.fromList([1]),
          Uint8List(25000001),
        ],
      }, binaries: binaries),
      throwsA(isA<BlobTooLarge>()),
    );
    expect(await blobs.list(), isEmpty);
  });

  test('shares paragraphs, links and photos in editor order', () async {
    final blocks = await shareBlocks({
      'text': ['First\r\nSee (https://example.org/a).', 'https://example.org/b'],
      'images': [
        Uint8List.fromList([1, 2, 3]),
        Uint8List.fromList([4]),
      ],
    });
    expect(blocks.map((b) => b['type']), [
      'paragraph',
      'paragraph',
      'paragraph',
      'image',
      'image',
      'paragraph',
    ]);
    expect((blocks[1]['data'] as Map)['delta'], [
      {'insert': 'See ('},
      {
        'insert': 'https://example.org/a',
        'attributes': {'href': 'https://example.org/a'},
      },
      {'insert': ').'},
    ]);
    final original = noteDocumentFromLines(['Original']);
    final appended = appendShare(original, blocks);
    expect(documentLines(original), ['Original']);
    expect(firstImage(appended), 'AQID');
    expect(documentLines(appended), [
      'Original',
      'First',
      'See (https://example.org/a).',
      'https://example.org/b',
      '',
    ]);
    expect(
      await shareBlocks({
        'text': [' ', null],
        'images': [false],
      }),
      isEmpty,
    );
  });

  test('share rechecks the target and appends to its latest revision', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('share'));
    final note = await store.createNote(document: noteDocumentFromLines(['Original']));
    final blocks = await shareBlocks({
      'text': ['Shared'],
    });
    await store.updateDocument(note.id, noteDocumentFromLines(['Edited']));
    final saved = await store.editWritableDocument(note.id, (doc) => appendShare(doc, blocks));
    expect(saved?.plainText, 'Edited\nShared');
    await store.saveLocked(note.id, {'sealed': true}, 'Edited');
    expect(await store.editWritableDocument(note.id, (_) => fail('locked')), isNull);
    expect((await store.note(note.id))?.lock, {'sealed': true});
  });

  test('widget JSON bounds folder rows and omits private, deleted and unselected text', () async {
    var time = 0;
    final store = await NotesStore.open(
      await newDatabaseFactoryMemory().openDatabase('widgets'),
      now: () => ++time,
    );
    final folder = await store.createFolder('Travel');
    final notes = [
      for (var i = 0; i < 5; i++)
        await store.createNote(
          folderId: folder.id,
          document: noteDocumentFromLines(['Day $i', 'Body $i']),
        ),
    ];
    final deleted = notes.last.copyWith(deletedAt: () => 1);
    final locked = notes[3].copyWith(lock: () => {'sealed': 'secret'}, preview: 'private body');
    final folders = await store.folders();
    String snapshot(bool lockedApp) => widgetSnapshot(
      notes: [...notes.take(3), locked, deleted],
      folders: folders,
      noteIds: {locked.id, deleted.id, notes[0].id},
      folderIds: {folder.id},
      appLocked: lockedApp,
    );
    final json = snapshot(false);
    expect(json, isNot(contains('private body')));
    expect(json, isNot(contains('sealed')));
    expect(json, isNot(contains('Body 2')));
    expect(json, isNot(contains(deleted.id)));
    final data = jsonDecode(json) as Map;
    expect(data['notes'][locked.id], {'id': locked.id, 'title': 'Day 3', 'locked': true});
    expect(data['notes'][notes[0].id]['preview'], 'Body 0');
    expect((data['folders'][folder.id]['notes'] as List).map((n) => n['title']), [
      'Day 3',
      'Day 2',
      'Day 1',
    ]);
    expect(jsonDecode(snapshot(true)), {'appLocked': true, 'notes': {}, 'folders': {}});
  });
}
