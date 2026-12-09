import 'dart:typed_data';

import '../data/sync_record.dart';

/// A remote that stores synced records. Cloudflare R2 (through a Worker) is the
/// first backend; the store, editor and screens do not depend on which one runs.
abstract interface class SyncBackend {
  /// A notice to display when the remote can be read but cannot accept writes.
  Future<String?> writeNotice();

  /// Which content hashes the server does not have.
  Future<Set<String>> missing(Set<String> ids);

  Future<void> upload(String id, Uint8List bytes);

  /// Returns null when the server does not have this blob.
  Future<Uint8List?> download(String id);

  /// Records the server stored after [cursor], oldest first. With [rewind] the
  /// server also re-sends a short window before the cursor, which covers small
  /// clock differences between its machines. Records may arrive twice.
  Future<PullPage> pull(String cursor, {required bool rewind});

  /// Sends local changes. The server keeps the newer `updatedAt` per record.
  Future<PushResult> push(List<SyncRecord> records);
}

/// Uploads a new password and its envelopes at one server commit point.
abstract interface class RotationSyncBackend implements SyncBackend {
  Future<void> rotatePassword(SyncRecord check, List<SyncRecord> notes);
}

class PullPage {
  const PullPage({required this.records, required this.cursor, required this.hasMore});

  final List<SyncRecord> records;

  /// Opaque; pass it back unchanged.
  final String cursor;
  final bool hasMore;
}

class PushResult {
  const PushResult({
    required this.accepted,
    required this.newer,
    this.rejectedLocks = const {},
    this.rejectedPlaintext = const {},
  });

  /// Records the server stored, with the `updatedAt` it stored.
  final List<({SyncKey key, int updatedAt})> accepted;

  /// Records where the server already held a newer version.
  final List<SyncRecord> newer;

  final Set<SyncKey> rejectedLocks;
  final Set<SyncKey> rejectedPlaintext;
}

class SyncException implements Exception {
  const SyncException(this.message, {this.unauthorized = false, this.retryable = false});

  final String message;
  final bool unauthorized;
  final bool retryable;

  @override
  String toString() => message;
}

class SyncRotationConflict extends SyncException {
  const SyncRotationConflict(super.message);
}

class SyncServerUpdateRequired extends SyncException {
  const SyncServerUpdateRequired() : super('Update the sync server to keep syncing.');
}

class SyncClientUpdateRequired extends SyncException {
  const SyncClientUpdateRequired() : super('Update Raynotes to keep syncing.');
}
