import 'dart:typed_data';

import 'binary_ref.dart';
import 'blob_store.dart';

class BinaryResolver {
  const BinaryResolver({this.store, this.fetchBlob});

  final Future<BlobStore?>? store;
  final Future<Uint8List?> Function(String id)? fetchBlob;

  Future<Uint8List?> loadBinary(String value) async {
    final ref = BinaryRef.parse(value);
    final id = ref?.id;
    if (id == null) return ref?.inlineBytes;
    final blobs = await store;
    final local = await blobs?.get(value);
    return local ?? await fetchBlob?.call(id);
  }
}
