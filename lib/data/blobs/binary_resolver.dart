import 'dart:typed_data';

import 'binary_ref.dart';
import 'blob_store.dart';

class BinaryResolver {
  const BinaryResolver({this.store});

  final Future<BlobStore?>? store;

  Future<Uint8List?> loadBinary(String value) async {
    final ref = BinaryRef.parse(value);
    if (ref == null || !ref.isBlob) return ref?.inlineBytes;
    final blobs = await store;
    final local = await blobs?.get(value);
    // Protocol 4 can fetch a missing id on demand here.
    return local;
  }
}
