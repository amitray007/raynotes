import 'dart:convert';
import 'dart:typed_data';

import 'binary_ref.dart';
import 'blob_store.dart';

const blobWritesEnabled = bool.fromEnvironment('RAYNOTES_BLOB_WRITES');

typedef BinaryWriter = Future<String> Function(Uint8List bytes);

class BinaryResolver {
  const BinaryResolver({this.store});

  final Future<BlobStore?>? store;

  Future<String> storeBinary(Uint8List bytes, {bool inline = false}) async {
    if (blobWritesEnabled && !inline) {
      try {
        final blobs = await store;
        if (blobs != null) return await blobs.put(bytes);
      } catch (_) {
        // A failed blob write must not discard the media the user just added.
      }
    }
    return base64Encode(bytes);
  }

  Future<Uint8List?> loadBinary(String value) async {
    final ref = BinaryRef.parse(value);
    if (ref == null || !ref.isBlob) return ref?.inlineBytes;
    final blobs = await store;
    final local = await blobs?.get(value);
    // Protocol 4 can fetch a missing id on demand here.
    return local;
  }
}
