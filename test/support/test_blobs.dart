import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_client_memory.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/blob_store_indexed_db.dart';

Future<IndexedDbBlobStore> openTestBlobs() async {
  final blobs = await IndexedDbBlobStore.open(newIdbFactoryMemory());
  addTearDown(blobs.close);
  return blobs;
}

Future<void> expectWrittenBinary(
  String value,
  BlobStore blobs,
  Uint8List bytes, {
  bool inline = false,
}) async {
  final ref = 'rnblob:${await blobIdFor(bytes)}';
  expect(value.startsWith('rnblob:'), blobWritesEnabled && !inline);
  expect(await blobs.has(ref), blobWritesEnabled && !inline);
  final binaries = BinaryResolver(store: Future.value(blobs));
  expect(await binaries.loadBinary(value), bytes);
}
