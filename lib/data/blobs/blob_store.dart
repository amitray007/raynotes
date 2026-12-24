import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show compute;

import 'blob_store_io.dart'
    if (dart.library.js_interop) 'blob_store_web.dart'
    show withOriginBlobLock;

export 'blob_store_io.dart' if (dart.library.js_interop) 'blob_store_web.dart' show openBlobStore;

// Match the sync Worker limit, in decimal bytes.
const maxBlobBytes = 25000000;

class BlobTooLarge implements Exception {
  const BlobTooLarge();
}

void checkBlobSize(int size) {
  if (size > maxBlobBytes) throw const BlobTooLarge();
}

abstract interface class BlobStore {
  Future<String> put(Uint8List bytes);
  Future<Uint8List?> get(String ref);
  Future<bool> has(String ref);
  Future<void> delete(String ref);

  /// Leaves blobs written at or after [cutoff] for a writer to finish publishing.
  Future<void> deleteIfOlderThan(String ref, DateTime cutoff);

  /// Lists the canonical references currently in the store.
  Future<List<String>> list();
}

/// Lets a backup inspect and restore local blobs without redundant reads or hashes.
abstract interface class BackupBlobAccess {
  Future<int?> byteLength(String ref);

  /// Checks [id] before publishing [bytes], and returns false on a mismatch.
  Future<bool> putBackupBlob(String id, Uint8List bytes);
}

/// Serializes blob maintenance and sync for one store. On web the same lock
/// also covers other tabs on the origin.
class BlobJobQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() job) {
    final result = _tail.then((_) => withOriginBlobLock(job));
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

/// [blobIdFor] without a long stall of the UI for a large blob.
Future<String> hashBlob(Uint8List bytes) => bytes.length >= 1024 * 1024
    ? compute(blobIdFor, bytes, debugLabel: 'Hash note media')
    : blobIdFor(bytes);

Future<String> blobIdFor(Uint8List bytes) async =>
    (await Sha256().hash(bytes)).bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
