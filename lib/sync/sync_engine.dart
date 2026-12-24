import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/foundation.dart';

import '../data/blobs/binary_ref.dart';
import '../data/blobs/blob_store.dart';
import '../data/store.dart';
import '../data/sync_record.dart';
import 'blob_downloads.dart';
import 'sync_backend.dart';
import 'worker_backend.dart';

const _endpointKey = 'sync.endpoint';
const _tokenKey = 'sync.token';
const _cursorKey = 'sync.cursor';
const _lastSyncedKey = 'sync.lastSyncedAt';
const _pushBatch = 100;
const _blobUploadConcurrency = 4;

enum SyncPhase { off, idle, syncing, failed, readOnly, updateServer, updateClient }

@immutable
class SyncStatus {
  const SyncStatus(
    this.phase, {
    this.lastSyncedAt,
    this.error,
    this.notice,
    this.hasLockRecoveries = false,
    this.hasLocalCopies = false,
    this.hasMissingBlobs = false,
  });

  final SyncPhase phase;
  final int? lastSyncedAt;
  final String? error;
  final String? notice;
  final bool hasLockRecoveries;
  final bool hasLocalCopies;
  final bool hasMissingBlobs;
}

class SyncSettings {
  const SyncSettings({required this.endpoint, required this.token});

  final String endpoint;
  final String token;

  bool get complete => endpoint.isNotEmpty && token.isNotEmpty;
}

typedef BackendFactory = SyncBackend Function(SyncSettings settings);

SyncBackend workerBackend(SyncSettings settings) =>
    WorkerSyncBackend(endpoint: Uri.parse(settings.endpoint), token: settings.token);

/// Pushes pending local changes, then pulls remote ones. Runs on a timer, after
/// local edits, and on request. One run at a time.
class SyncEngine {
  SyncEngine(
    NotesStore store, {
    Future<void> Function()? purgeExpiredTrash,
    this._blobs,
    this.backendFactory = workerBackend,
    this.interval = const Duration(minutes: 1),
    this.editDelay = const Duration(seconds: 3),
  }) : _store = store,
       _purgeExpiredTrash = purgeExpiredTrash ?? store.purgeExpiredTrash;

  final NotesStore _store;
  final Future<BlobStore?>? _blobs;
  final Future<void> Function() _purgeExpiredTrash;
  final BackendFactory backendFactory;
  final Duration interval;
  final Duration editDelay;

  final status = ValueNotifier(const SyncStatus(SyncPhase.off));
  Timer? _timer;
  Timer? _editTimer;
  Future<void>? _running;

  final _availableBlobs = StreamController<String>.broadcast();
  Stream<String> get availableBlobs => _availableBlobs.stream;

  BlobDownloads? _downloads;
  bool _disposed = false;

  Future<SyncSettings> settings() async {
    final values = await _store.readMetaEntries([_endpointKey, _tokenKey]);
    return SyncSettings(
      endpoint: values[_endpointKey] as String? ?? '',
      token: values[_tokenKey] as String? ?? '',
    );
  }

  BlobDownloads _downloadsFor(SyncSettings config) {
    final current = _downloads;
    if (current != null && current.endpoint == config.endpoint && current.token == config.token) {
      return current;
    }
    current?.dispose();
    return _downloads = BlobDownloads(
      _store,
      _blobs,
      backendFactory(config),
      config.endpoint,
      config.token,
      onAvailable: (id) {
        if (!_disposed) _availableBlobs.add(id);
      },
    );
  }

  Future<Uint8List?> fetchBlob(String id) async {
    if (_disposed || _blobs == null) return null;
    try {
      final config = await settings();
      if (!config.complete || _disposed) return null;
      return await _downloadsFor(config).fetch(id);
    } catch (_) {
      // A reader can keep its placeholder until the blob is available.
      return null;
    }
  }

  /// Saves new settings. A different server gets every record and is read
  /// from the beginning.
  Future<void> saveSettings(SyncSettings next) async {
    await _running;
    final endpoint = next.endpoint.trim();
    final token = next.token.trim();
    // A sync that still runs, here or in another tab, must not confirm changes for the new server.
    await _store.runBlobJob(() async {
      final current = await settings();
      if (current.endpoint != endpoint || current.token != token) {
        _downloads?.dispose();
        _downloads = null;
      }
      final values = {_endpointKey: endpoint, _tokenKey: token};
      if (current.endpoint == endpoint) {
        await _store.writeMetaEntries(values);
      } else {
        await _store.markAllPending(settings: {...values, _cursorKey: ''});
      }
    });
    await syncNow();
  }

  /// Makes the next sync read every record again.
  Future<void> pullEverything() => _store.writeMeta(_cursorKey, '');

  Future<void> start() async {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => syncNow());
    final last = await _store.readMeta<int>(_lastSyncedKey);
    final configured = (await settings()).complete;
    _publish(SyncStatus(configured ? SyncPhase.idle : SyncPhase.off, lastSyncedAt: last));
    await syncNow();
  }

  /// Schedules a sync shortly after the user stops editing.
  void noteLocalChange() {
    if (_disposed) return;
    _editTimer?.cancel();
    _editTimer = Timer(editDelay, syncNow);
  }

  Future<void> syncNow() => _running ??= _run().whenComplete(() => _running = null);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _downloads?.dispose();
    unawaited(_availableBlobs.close());
    _timer?.cancel();
    _editTimer?.cancel();
    status.dispose();
  }

  void _publish(SyncStatus next) {
    if (!_disposed) status.value = next;
  }

  Future<void> _run() async {
    if (_disposed) return;
    final configured = (await settings()).complete;
    final last = await _store.readMeta<int>(_lastSyncedKey);
    if (_disposed) return;
    if (!configured) {
      if (_timer != null) await _purgeExpiredTrash();
      _publish(SyncStatus(SyncPhase.off, lastSyncedAt: last));
      return;
    }
    await _store.runBlobJob(() async {
      // The server can change while this run waits for its turn.
      final config = await settings();
      if (config.complete) await _syncConfigured(config, last);
    });
  }

  Future<void> _syncConfigured(SyncSettings config, int? last) async {
    if (_disposed) return;
    _publish(SyncStatus(SyncPhase.syncing, lastSyncedAt: last));
    BlobDownloads? paused;
    try {
      final downloads = paused = _downloadsFor(config)..pause();
      final affected = ChangedFolders();
      final notice = await downloads.checkProtocol(refresh: true);
      final blocked = notice == null ? await _push(downloads, affected) : const <SyncKey>{};
      await _pull(downloads, affected, readOnly: notice != null, blocked: blocked);
      // Pull first so a remote restore can win before a local expiry.
      await _purgeExpiredTrash();
      final now = DateTime.now().millisecondsSinceEpoch;
      await _store.writeMeta(_lastSyncedKey, now);
      _publish(
        SyncStatus(
          notice == null ? SyncPhase.idle : SyncPhase.readOnly,
          lastSyncedAt: now,
          notice: notice,
          hasLockRecoveries: await _store.hasLockRecoveries(),
          hasLocalCopies: await _store.hasLocalSyncCopies(),
          hasMissingBlobs: blocked.isNotEmpty,
        ),
      );
    } on SyncException catch (e) {
      if (e is SyncClientUpdateRequired) _downloads?.invalidateProtocol();
      _publish(
        SyncStatus(
          switch (e) {
            SyncServerUpdateRequired() => SyncPhase.updateServer,
            SyncClientUpdateRequired() => SyncPhase.updateClient,
            _ => SyncPhase.failed,
          },
          lastSyncedAt: last,
          error: e.message,
          hasLockRecoveries: await _store.hasLockRecoveries(),
        ),
      );
    } catch (e) {
      // A bad address or an unexpected reply must not leave the status stuck
      // on syncing or crash the timer.
      _publish(SyncStatus(SyncPhase.failed, lastSyncedAt: last, error: '$e'));
    } finally {
      paused?.resume();
    }
  }

  Future<Set<SyncKey>> _push(
    BlobDownloads downloads,
    ChangedFolders affected, {
    bool retry = true,
  }) async {
    final backend = downloads.backend;
    var allPending = await _store.pendingChanges();
    var blocked = await _uploadBlobs(backend, allPending);
    final newServer = (await _store.readMeta<String>(_cursorKey) ?? '').isEmpty;
    if (await _store.hasUnconfirmedLockUploads() || (newServer && await _store.hasSyncedLocks())) {
      // A lock change must name the envelope on the server. Read which one that is.
      await _pull(downloads, affected, readOnly: false, blocked: blocked);
      allPending = await _store.pendingChanges();
      blocked = await _uploadBlobs(backend, allPending);
    }
    final pending = allPending.where((record) => !blocked.contains(record.key)).toList();
    if (backend is RotationSyncBackend) {
      final index = pending.indexWhere(
        (record) => record.key == notePasswordSyncKey && record.data['previousRevisions'] != null,
      );
      if (index >= 0) {
        final check = pending.removeAt(index);
        // The server still counts these notes as locked under the old
        // password. Send their authenticated unlocks and tombstones first.
        final unlocks = pending.where((record) => record.unlockBase != null).toList();
        await _pushRecords(downloads, unlocks, affected);
        pending.removeWhere((record) => record.unlockBase != null);
        final revision = (check.data['check'] as Map)['salt'] as String;
        final notes = pending
            .where(
              (record) =>
                  record.key.kind == SyncKind.note &&
                  (record.data['lock'] as Map?)?[lockRevisionKey] == revision,
            )
            .toList();
        if (allPending.any((record) => record.unlockBase != null && blocked.contains(record.key))) {
          // Rotating before these unlocks land would leave old envelopes on the server.
          pending.removeWhere(notes.contains);
        } else {
          await _store.recordLockUploads([check, ...notes]);
          try {
            await backend.rotatePassword(check, notes);
          } on SyncRotationConflict {
            if (await _rejectRotation(downloads, check, affected, blocked) || !retry) rethrow;
            // No password is on the server yet, so a note there is newer. Take it and go on.
            await _pull(downloads, affected, readOnly: false, blocked: blocked);
            return _push(downloads, affected, retry: false);
          }
          await _store.markSynced(check.key, check.updatedAt, acceptedRevision: revision);
        }
      }
    }
    await _pushRecords(downloads, pending, affected);
    return blocked;
  }

  Future<Set<SyncKey>> _uploadBlobs(SyncBackend backend, List<SyncRecord> pending) async {
    final references = <SyncKey, Set<String>>{};
    for (final record in pending) {
      final ids = recordBlobIds(record);
      if (ids.isNotEmpty) references[record.key] = ids;
    }
    if (references.isEmpty) return const {};
    final missing = await backend.missing(references.values.expand((ids) => ids).toSet());
    if (missing.isEmpty) return const {};
    final blobs = await _blobs;
    final unavailable = <String>{};
    final ids = missing.iterator;
    Future<void> upload() async {
      while (ids.moveNext()) {
        final id = ids.current;
        try {
          final bytes = await blobs?.get('${BinaryRef.prefix}$id');
          if (bytes == null || bytes.length > maxBlobBytes) {
            unavailable.add(id);
          } else {
            await backend.upload(id, bytes);
          }
        } catch (_) {
          unavailable.add(id);
        }
      }
    }

    await Future.wait([for (var i = 0; i < _blobUploadConcurrency; i++) upload()]);
    return {
      for (final entry in references.entries)
        if (entry.value.any(unavailable.contains)) entry.key,
    };
  }

  Future<void> _pushRecords(
    BlobDownloads downloads,
    List<SyncRecord> pending,
    ChangedFolders affected,
  ) async {
    final acknowledgments = <SyncAcknowledgment>[];

    Future<void> acknowledge() async {
      if (acknowledgments.isEmpty) return;
      await _store.markSyncedBatch(acknowledgments);
      acknowledgments.clear();
    }

    try {
      for (var i = 0; i < pending.length; i += _pushBatch) {
        final batch = pending.sublist(i, min(i + _pushBatch, pending.length));
        final submitted = {for (final record in batch) record.key: record};
        await _store.recordLockUploads(batch);
        final result = await downloads.backend.push(batch);
        var hasLockChanges = false;
        for (final accepted in result.accepted) {
          final record = submitted[accepted.key];
          if (record == null) {
            throw const SyncException('The server acknowledged an unsent record.');
          }
          final acceptedLock = record.data['lock'] as Map?;
          final acceptedRevision = (record.data['check'] as Map?)?['salt'] as String?;
          hasLockChanges |=
              acceptedLock != null ||
              record.unlockBase != null ||
              accepted.key == notePasswordSyncKey;
          acknowledgments.add((
            key: accepted.key,
            updatedAt: min(accepted.updatedAt, record.updatedAt),
            acceptedRevision: acceptedRevision,
            acceptedLock: acceptedLock,
          ));
        }
        final hasRejections =
            result.newer.isNotEmpty ||
            result.rejectedLocks.isNotEmpty ||
            result.rejectedPlaintext.isNotEmpty;
        if (hasLockChanges || hasRejections) await acknowledge();
        if (hasRejections) {
          await downloads.enqueue(result.newer.expand(recordBlobIds).toSet());
          await _store.applyRemote(
            result.newer,
            reconcileAfterPull: affected,
            rejectedLocks: batch.where((record) => result.rejectedLocks.contains(record.key)),
            rejectedPlaintext: result.rejectedPlaintext,
          );
        }
      }
    } finally {
      await acknowledge();
    }
  }

  /// Restores the password on the server. Returns false when it has none.
  Future<bool> _rejectRotation(
    BlobDownloads downloads,
    SyncRecord submitted,
    ChangedFolders affected,
    Set<SyncKey> blocked,
  ) async {
    final first = await downloads.backend.pull('', rewind: true);
    for (final remote in first.records.where((record) => record.key == notePasswordSyncKey)) {
      await pullEverything();
      if (!await _store.rejectPasswordRotation(submitted, remote)) return true;
      await _pull(downloads, affected, readOnly: false, blocked: blocked);
      throw const SyncException(
        'The server password is active again. Use Note Lock to recover local changes '
        'with the attempted new password.',
      );
    }
    return false;
  }

  Future<void> _pull(
    BlobDownloads downloads,
    ChangedFolders affected, {
    required bool readOnly,
    required Set<SyncKey> blocked,
  }) async {
    final cursor = await _store.readMeta<String>(_cursorKey) ?? '';
    final blobIds = <String>{};
    Future<void> apply(PullPage page) async {
      await _store.applyRemote(
        page.records,
        reconcileAfterPull: affected,
        preservePending: readOnly,
        preservePendingNotes: blocked,
      );
      if (!readOnly) blobIds.addAll(page.records.expand(recordBlobIds));
    }

    var page = await downloads.backend.pull(cursor, rewind: true);
    try {
      while (true) {
        final current = page;
        // Fetch the next page while the current page commits. Apply pages in cursor order.
        await Future.wait<void>([
          apply(current),
          if (current.hasMore)
            downloads.backend.pull(current.cursor, rewind: false).then<void>((next) {
              page = next;
            }),
        ]);
        if (!current.hasMore) break;
      }
    } finally {
      await downloads.enqueue(blobIds);
    }
    // A note and its recovered folder can arrive on different pages.
    await _store.reconcileFolders(affected);
    if (!readOnly) await _store.writeMeta(_cursorKey, page.cursor);
  }
}
