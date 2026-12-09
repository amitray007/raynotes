import '../store.dart';
import 'binary_resolver.dart';
import 'blob_store.dart';
import 'document_binaries.dart';

const blobMigrationKey = 'migration.blobs.v1';
const _batchSize = 8;

/// Moves the clear media in an existing database into the blob store.
class BlobMigration {
  BlobMigration(this.store, this.blobs);

  final NotesStore store;
  final BlobStore blobs;

  /// Returns false when an editor or a concurrent write deferred a row.
  Future<bool> run({void Function()? onChanged}) => store.runBlobJob(() => _run(onChanged));

  Future<bool> _run(void Function()? onChanged) async {
    if (!blobWritesEnabled) return false;
    final state = await store.readMeta<String>(blobMigrationKey);
    if (state == 'done') return true;
    if (state != 'compact') {
      final notes = await _rewriteRows(recovery: false, onChanged: onChanged);
      final recoveries = await _rewriteRows(recovery: true);
      if (!notes || !recoveries) return false;
      await store.writeMeta(blobMigrationKey, 'compact');
    }
    await store.compactAfterBlobMigration();
    await store.writeMeta(blobMigrationKey, 'done');
    return true;
  }

  Future<bool> _rewriteRows({required bool recovery, void Function()? onChanged}) async {
    final progressKey = '$blobMigrationKey.${recovery ? 'recoveries' : 'notes'}';
    final progress = await store.readMeta<Object>(progressKey);
    if (progress == 'done') return true;
    final map = progress as Map?;
    final deferred = ((map?['deferred'] as List?) ?? const []).cast<String>().toSet();

    if (map?['scanned'] == true) {
      for (final key in deferred.toList()) {
        if (await _rewrite(key, recovery: recovery, onChanged: onChanged)) deferred.remove(key);
        await Future<void>.delayed(Duration.zero);
      }
    } else {
      final after = map?['after'] as String?;
      final keys = await store.blobMigrationKeys(recovery: recovery);
      var count = 0;
      for (final key in keys) {
        if (after != null && key.compareTo(after) <= 0) continue;
        if (!await _rewrite(key, recovery: recovery, onChanged: onChanged)) deferred.add(key);
        if (++count % _batchSize == 0) {
          await store.writeMeta(progressKey, {'after': key, 'deferred': deferred.toList()});
        }
        // Large photos take CPU time to decode and hash. Let frames and input run between rows.
        await Future<void>.delayed(Duration.zero);
      }
    }

    final done = deferred.isEmpty;
    await store.writeMeta(
      progressKey,
      done ? 'done' : {'scanned': true, 'deferred': deferred.toList()},
    );
    return done;
  }

  Future<bool> _rewrite(String key, {required bool recovery, void Function()? onChanged}) async {
    final note = await store.blobMigrationNote(key, recovery: recovery);
    if (note == null || note.locked || note.purged || !mayHaveInlineNoteBlobs(note.document)) {
      return true;
    }
    if (!recovery && store.hasOpenNoteEditor(key)) return false;
    // A failed put must leave the checkpoint behind this row.
    final document = await replaceInlineNoteBlobs(note.document, blobs.put);
    if (identical(document, note.document)) return true;
    final applied = await store.replaceBlobMigrationDocument(
      key,
      note,
      document,
      recovery: recovery,
    );
    if (applied && !recovery && !isLocalSyncCopy(key)) onChanged?.call();
    return applied;
  }
}
