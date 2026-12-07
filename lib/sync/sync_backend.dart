import '../data/sync_record.dart';

/// A remote that stores synced records. Cloudflare R2 (through a Worker) is the
/// first backend; the store, editor and screens do not depend on which one runs.
abstract interface class SyncBackend {
  /// Records the server stored after [cursor], oldest first.
  Future<PullPage> pull(int cursor);

  /// Sends local changes. The server keeps the newer `updatedAt` per record.
  Future<PushResult> push(List<SyncRecord> records);
}

class PullPage {
  const PullPage({required this.records, required this.cursor, required this.hasMore});

  final List<SyncRecord> records;
  final int cursor;
  final bool hasMore;
}

class PushResult {
  const PushResult({required this.accepted, required this.newer});

  /// Records the server stored, with the `updatedAt` it stored.
  final List<({SyncKey key, int updatedAt})> accepted;

  /// Records where the server already held a newer version.
  final List<SyncRecord> newer;
}

class SyncException implements Exception {
  const SyncException(this.message, {this.unauthorized = false});

  final String message;
  final bool unauthorized;

  @override
  String toString() => message;
}
