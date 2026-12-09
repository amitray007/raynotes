import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:idb_shim/idb_client_memory.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/blob_store_indexed_db.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';

const _hello = 'rnblob:2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';

void main() {
  test('file blobs publish by hash, deduplicate, and survive reopening', () async {
    final support = await Directory.systemTemp.createTemp('raynotes-blobs-');
    addTearDown(() => support.delete(recursive: true));

    final store = await FileBlobStore.open(support);
    await _exercise(store, () => FileBlobStore.open(support));

    final directory = Directory('${support.path}/blobs');
    expect(await directory.list().toList(), isEmpty);
    await directory.createTemp('.write-');
    await File('${directory.path}/unexpected.txt').writeAsString('not a blob');
    expect(await store.list(), isEmpty);
  });

  test('IndexedDB blobs deduplicate and survive reopening', () async {
    final factory = newIdbFactoryMemory();
    final store = await IndexedDbBlobStore.open(factory);
    addTearDown(store.close);
    await _exercise(store, () async {
      final reopened = await IndexedDbBlobStore.open(factory);
      addTearDown(reopened.close);
      return reopened;
    });
  });
}

Future<void> _exercise(BlobStore store, Future<BlobStore> Function() reopen) async {
  final bytes = Uint8List.fromList('hello'.codeUnits);
  expect(await store.list(), isEmpty);
  expect(await store.get(_hello), isNull);
  expect(await store.has(_hello), isFalse);
  final oversized = Uint8List(25000001);
  await expectLater(store.put(oversized), throwsA(isA<BlobTooLarge>()));
  await expectLater(
    const BinaryResolver().storeBinary(oversized, inline: true),
    throwsA(isA<BlobTooLarge>()),
  );
  expect(await store.list(), isEmpty);

  expect(await Future.wait([store.put(bytes), store.put(bytes)]), [_hello, _hello]);
  bytes[0] = 0;
  expect(await store.list(), [_hello]);

  final reopened = await reopen();
  final binaries = BinaryResolver(store: Future.value(reopened));
  expect(await reopened.has(_hello), isTrue);
  expect(await binaries.loadBinary(_hello), 'hello'.codeUnits);
  expect(await reopened.get('rnblob:../outside'), isNull);

  await reopened.delete('rnblob:../outside');
  await reopened.delete(_hello);
  await reopened.delete(_hello);
  expect(await store.get(_hello), isNull);
  expect(await store.list(), isEmpty);
}
