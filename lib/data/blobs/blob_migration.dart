import '../store.dart';
import 'binary_resolver.dart';
import 'blob_store.dart';
import 'document_binaries.dart';

const blobMigrationKey = 'migration.blobs.v1';
// Amortize checkpoint writes and note list updates across more rows while
// yielding to input between rows.
const _batchSize = 32;

/// Moves the clear media in an existing database into the blob store.
class BlobMigration {
  BlobMigration(this.store, this.blobs);

  final NotesStore store;
  final BlobStore blobs;

  /// Returns false when an editor or a concurrent write deferred a row.
  Future<bool> run() => store.runBlobJob(_run);

  Future<bool> _run() async {
    if (!blobWritesEnabled) return false;
    final state = await store.readMeta<String>(blobMigrationKey);
    if (state == 'done') return true;
    if (state != 'compact') {
      final notes = await _rewriteRows(recovery: false);
      final recoveries = await _rewriteRows(recovery: true);
      if (!notes || !recoveries) return false;
      await store.writeMeta(blobMigrationKey, 'compact');
    }
    await store.compactAfterBlobMigration();
    await store.writeMeta(blobMigrationKey, 'done');
    return true;
  }

  Future<bool> _rewriteRows({required bool recovery}) async {
    final progressKey = '$blobMigrationKey.${recovery ? 'recoveries' : 'notes'}';
    final progress = await store.readMeta<Object>(progressKey);
    if (progress == 'done') return true;
    final map = progress as Map?;
    final deferred = ((map?['deferred'] as List?) ?? const []).cast<String>().toSet();

    final scanned = map?['scanned'] == true;
    final keys = scanned
        ? deferred.toList()
        : await store.blobMigrationKeys(recovery: recovery, after: map?['after'] as String?);
    for (var start = 0; start < keys.length; start += _batchSize) {
      final batch = keys.skip(start).take(_batchSize);
      final rewrites = <BlobMigrationRewrite>[];
      for (final key in batch) {
        final note = await store.blobMigrationNote(key, recovery: recovery);
        deferred.remove(key);
        if (note != null && !note.locked && !note.purged && mayHaveInlineNoteBlobs(note.document)) {
          if (!recovery && store.hasOpenNoteEditor(key)) {
            deferred.add(key);
          } else {
            final document = await replaceInlineNoteBlobs(
              note.document,
              blobs.put,
              decodeInBackground: true,
            );
            if (!identical(document, note.document)) {
              rewrites.add((key: key, expected: note, document: document));
            }
          }
        }
        // Let input run between row preparations even when storage calls complete immediately.
        await Future<void>.delayed(Duration.zero);
      }
      if (rewrites.isNotEmpty) {
        deferred.addAll(await store.replaceBlobMigrationDocuments(rewrites, recovery: recovery));
      }
      // Checkpoint only after all row changes in this batch have committed.
      if (!scanned) {
        await store.writeMeta(progressKey, {'after': batch.last, 'deferred': deferred.toList()});
      }
    }

    final done = deferred.isEmpty;
    await store.writeMeta(
      progressKey,
      done ? 'done' : {'scanned': true, 'deferred': deferred.toList()},
    );
    return done;
  }
}
