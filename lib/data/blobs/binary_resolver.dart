import 'dart:convert';
import 'dart:typed_data';

import 'binary_ref.dart';
import 'blob_store.dart';

const blobWritesEnabled = bool.fromEnvironment('RAYNOTES_BLOB_WRITES', defaultValue: true);

typedef BinaryWriter = Future<String> Function(Uint8List bytes);

class BinaryResolver {
  const BinaryResolver({this.store, this.fetchBlob, this.availableBlobs});

  final Future<BlobStore?>? store;
  final Future<Uint8List?> Function(String id)? fetchBlob;
  final Stream<String>? Function()? availableBlobs;

  Future<String> storeBinary(Uint8List bytes, {bool inline = false}) async {
    checkBlobSize(bytes.length);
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

  Future<int?> binaryLength(String value) async {
    final id = BinaryRef.idOf(value);
    final blobs = await store;
    if (blobs case final BackupBlobAccess access when id != null) {
      return await access.byteLength(value) ?? (await fetchBlob?.call(id))?.length;
    }
    return (await loadBinary(value))?.length;
  }

  Future<Uint8List?> loadBinary(String value) async {
    final ref = BinaryRef.parse(value);
    final id = ref?.id;
    if (id == null) return ref?.inlineBytes;
    final blobs = await store;
    final local = await blobs?.get(value);
    return local ?? await fetchBlob?.call(id);
  }
}
