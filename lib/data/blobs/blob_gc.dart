import '../store.dart';
import 'binary_ref.dart';
import 'blob_migration.dart';
import 'blob_store.dart';

/// Deletes local blobs that have no live root and are past the grace period.
class BlobGc {
  BlobGc(this.store, this.blobs, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final NotesStore store;
  final BlobStore blobs;
  final DateTime Function() _now;

  Future<void> run() => store.runBlobJob(() async {
    if (await store.readMeta<String>(blobMigrationKey) != 'done') return;
    final now = _now();
    final cutoff = now.subtract(const Duration(days: 7));
    await store.sweepBlobRoots(now, (roots) async {
      for (final ref in await blobs.list()) {
        if (!roots.contains(BinaryRef.idOf(ref))) await blobs.deleteIfOlderThan(ref, cutoff);
      }
    });
  });
}
