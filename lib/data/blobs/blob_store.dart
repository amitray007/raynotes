import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

export 'blob_store_io.dart' if (dart.library.js_interop) 'blob_store_web.dart' show openBlobStore;

abstract interface class BlobStore {
  Future<String> put(Uint8List bytes);
  Future<Uint8List?> get(String ref);
  Future<bool> has(String ref);
  Future<void> delete(String ref);

  /// Lists the canonical references currently in the store.
  Future<List<String>> list();
}

Future<String> blobIdFor(Uint8List bytes) async =>
    (await Sha256().hash(bytes)).bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
