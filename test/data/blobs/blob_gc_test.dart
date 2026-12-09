import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_ref.dart';
import 'package:raynotes/data/blobs/blob_gc.dart';
import 'package:raynotes/data/blobs/blob_migration.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  test('keeps every row and queue root, and sweeps aged orphans once per day', () async {
    final support = await Directory.systemTemp.createTemp('raynotes-gc-');
    addTearDown(() => support.delete(recursive: true));
    final blobs = await FileBlobStore.open(support);
    final db = await newDatabaseFactoryMemory().openDatabase('notes.db');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    var now = DateTime.now();

    Future<String> write(int i, {required int ageDays}) async {
      final ref = await blobs.put(Uint8List.fromList([i]));
      await File('${support.path}/blobs/${BinaryRef.idOf(ref)}')
          .setLastModified(now.subtract(Duration(days: ageDays)));
      return ref;
    }

    final kept = <String>[
      for (var i = 0; i < 8; i++) await write(i, ageDays: 8),
      await write(8, ageDays: 1),
    ];
    final orphan = await write(9, ageDays: 8);
    final edited = await write(12, ageDays: 8);
    final release = store.holdNoteForEditing(
      'offline-draft',
      blobIds: () => [BinaryRef.idOf(edited)!],
    );
    final reused = await write(10, ageDays: 9);
    expect(await blobs.put(Uint8List.fromList([10])), reused);

    await store.createNote(document: _document(kept[0]));
    final trash = await store.createNote(document: _document(kept[1]));
    await store.trashNote(trash.id);
    await store.createNote(id: 'local-copy', document: _document(kept[2]));
    final draft = await store.saveRecoveredDraft(trash, _document(kept[3]));
    final recoveries = stringMapStoreFactory.store('lockRecoveries');
    await recoveries
        .record('old-draft')
        .put(db, draft!.copyWith(document: _document(kept[4])).toJson());
    final notes = stringMapStoreFactory.store('notes');
    await notes
        .record('old-tombstone')
        .put(
          db,
          trash.copyWith(id: 'old-tombstone', purged: true, document: _document(kept[5])).toJson(),
        );
    await store.updateBlobDownloads('https://first.test', add: {BinaryRef.idOf(kept[6])!});
    await store.updateBlobDownloads('https://second.test', add: {BinaryRef.idOf(kept[7])!});

    final gc = BlobGc(store, blobs, now: () => now);
    await gc.run();
    expect(await blobs.has(orphan), isTrue);

    await store.writeMeta(blobMigrationKey, 'done');
    await gc.run();
    expect(await blobs.list(), unorderedEquals([...kept, reused, edited]));
    release();

    final nextOrphan = await write(11, ageDays: 9);
    await gc.run();
    expect(await blobs.has(nextOrphan), isTrue);
    now = now.add(const Duration(days: 1));
    await gc.run();
    expect(await blobs.list(), unorderedEquals([...kept, reused]));
  });
}

Map<String, Object?> _document(String ref) {
  final doc = noteDocumentFromLines(['Photo']);
  (doc['document'] as Map)['data'] = {pageCoverAttribute: ref};
  return doc;
}
