import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_client.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/blob_store_indexed_db.dart';

void main() {
  test('the web backend round-trips bytes through browser IndexedDB', () async {
    final store = await openBlobStore() as IndexedDbBlobStore;
    const ref = 'rnblob:039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81';
    try {
      expect(await store.put(Uint8List.fromList([1, 2, 3])), ref);
      expect(await store.has(ref), isTrue);
      expect(await store.get(ref), [1, 2, 3]);
      expect(await store.list(), contains(ref));
      await store.delete(ref);
      expect(await store.has(ref), isFalse);
    } finally {
      store.close();
      await idbFactoryWeb.deleteDatabase('raynotes-blobs');
    }
  }, skip: !kIsWeb);

  test('upgrades legacy bytes in place and grants them a grace period', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final id = await blobIdFor(bytes);
    final ref = 'rnblob:$id';
    final legacy = await idbFactoryWeb.open(
      'raynotes-blobs',
      version: 1,
      onUpgradeNeeded: (event) => event.database.createObjectStore('blobs'),
    );
    final write = legacy.transaction('blobs', idbModeReadWrite);
    await write.objectStore('blobs').put(bytes, id);
    await write.completed;
    legacy.close();

    final blobs = await openBlobStore() as IndexedDbBlobStore;
    try {
      expect(await blobs.get(ref), bytes);
      final afterGrace = DateTime.now().add(const Duration(days: 8));
      await blobs.deleteIfOlderThan(ref, afterGrace);
      expect(await blobs.get(ref), bytes);
      await blobs.deleteIfOlderThan(ref, DateTime.now().subtract(const Duration(days: 7)));
      expect(await blobs.get(ref), bytes);
      await blobs.deleteIfOlderThan(ref, afterGrace);
      expect(await blobs.get(ref), isNull);
    } finally {
      blobs.close();
      await idbFactoryWeb.deleteDatabase('raynotes-blobs');
    }
  }, skip: !kIsWeb);

  test('separate job queues take turns on the same browser origin', () async {
    final entered = Completer<void>();
    final finish = Completer<void>();
    final first = BlobJobQueue().run(() async {
      entered.complete();
      await finish.future;
    });
    await entered.future;
    var ranSecond = false;
    final second = BlobJobQueue().run(() async => ranSecond = true);
    try {
      await Future<void>.delayed(Duration.zero);
      expect(ranSecond, isFalse);
    } finally {
      finish.complete();
      await Future.wait([first, second]);
    }
    expect(ranSecond, isTrue);
  }, skip: !kIsWeb);
}
