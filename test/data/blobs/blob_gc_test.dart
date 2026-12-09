import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_ref.dart';
import 'package:raynotes/data/blobs/blob_gc.dart';
import 'package:raynotes/data/blobs/blob_migration.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/data/blobs/document_binaries.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  test(
    'tracks orphan age across daily sweeps and clears it when an editor reuses the blob',
    () async {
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

      final kept = <String>[for (var i = 0; i < 8; i++) await write(i, ageDays: 8)];
      final orphan = await write(9, ageDays: 8);
      final edited = await write(12, ageDays: 8);
      var editorDocument = _document(edited);
      final release = store.holdNoteForEditing(
        'offline-draft',
        blobIds: () => noteBlobIds(editorDocument),
      );
      final reused = await write(10, ageDays: 9);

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
            trash
                .copyWith(id: 'old-tombstone', purged: true, document: _document(kept[5]))
                .toJson(),
          );
      await store.updateBlobDownloads('https://first.test', add: {BinaryRef.idOf(kept[6])!});
      await store.updateBlobDownloads('https://second.test', add: {BinaryRef.idOf(kept[7])!});

      final gc = BlobGc(store, blobs, now: () => now);
      await gc.run();
      expect(await blobs.has(orphan), isTrue);

      await store.writeMeta(blobMigrationKey, 'done');
      await gc.run();
      expect(await blobs.list(), unorderedEquals([...kept, orphan, reused, edited]));
      expect(await store.readMeta<Map>('maintenance.blobGc.orphans'), {
        BinaryRef.idOf(orphan)!: now.millisecondsSinceEpoch,
        BinaryRef.idOf(reused)!: now.millisecondsSinceEpoch,
      });

      final nextOrphan = await write(11, ageDays: 9);
      await gc.run(); // A second sweep on the same day would start its timer too early.
      editorDocument = _document(reused);
      now = now.add(const Duration(days: 1));
      await gc.run();
      editorDocument = _document(edited);
      now = now.add(const Duration(days: 1));
      await gc.run();

      now = now.add(const Duration(days: 4));
      await gc.run();
      expect(await blobs.has(orphan), isTrue);
      now = now.add(const Duration(days: 1));
      await gc.run();
      expect(await blobs.list(), unorderedEquals([...kept, reused, edited, nextOrphan]));

      now = now.add(const Duration(days: 1));
      await gc.run();
      expect(await blobs.list(), unorderedEquals([...kept, reused, edited]));
      now = now.add(const Duration(days: 1));
      await gc.run();
      expect(await blobs.list(), unorderedEquals([...kept, edited]));
      release();
    },
  );
}

Map<String, Object?> _document(String ref) {
  final doc = noteDocumentFromLines(['Photo']);
  (doc['document'] as Map)['data'] = {pageCoverAttribute: ref};
  return doc;
}
