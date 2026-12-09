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
}
