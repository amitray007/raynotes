import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/store.dart';
import '../data/sync_record.dart';
import 'sync_backend.dart';
import 'worker_backend.dart';

const _endpointKey = 'sync.endpoint';
const _tokenKey = 'sync.token';
const _cursorKey = 'sync.cursor';
const _lastSyncedKey = 'sync.lastSyncedAt';
const _pushBatch = 100;

enum SyncPhase { off, idle, syncing, failed, readOnly }

@immutable
class SyncStatus {
  const SyncStatus(
    this.phase, {
    this.lastSyncedAt,
    this.error,
    this.notice,
    this.hasLockRecoveries = false,
    this.hasLocalCopies = false,
  });

  final SyncPhase phase;
  final int? lastSyncedAt;
  final String? error;
  final String? notice;
  final bool hasLockRecoveries;
  final bool hasLocalCopies;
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
    this.backendFactory = workerBackend,
    this.interval = const Duration(minutes: 1),
    this.editDelay = const Duration(seconds: 3),
  }) : _store = store,
       _purgeExpiredTrash = purgeExpiredTrash ?? store.purgeExpiredTrash;

  final NotesStore _store;
  final Future<void> Function() _purgeExpiredTrash;
  final BackendFactory backendFactory;
  final Duration interval;
  final Duration editDelay;

  final status = ValueNotifier(const SyncStatus(SyncPhase.off));
  Timer? _timer;
  Timer? _editTimer;
  Future<void>? _running;

  Future<SyncSettings> settings() async => SyncSettings(
    endpoint: await _store.readMeta<String>(_endpointKey) ?? '',
    token: await _store.readMeta<String>(_tokenKey) ?? '',
  );

  /// Saves new settings. A different server gets every record and is read
  /// from the beginning.
  Future<void> saveSettings(SyncSettings next) async {
    await _running;
    final current = await settings();
    await _store.writeMeta(_endpointKey, next.endpoint.trim());
    await _store.writeMeta(_tokenKey, next.token.trim());
    if (current.endpoint != next.endpoint.trim()) {
      await _store.writeMeta(_cursorKey, '');
      await _store.markAllPending();
    }
    await syncNow();
  }

  Future<void> start() async {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => syncNow());
    final last = await _store.readMeta<int>(_lastSyncedKey);
    final configured = (await settings()).complete;
    status.value = SyncStatus(configured ? SyncPhase.idle : SyncPhase.off, lastSyncedAt: last);
    await syncNow();
  }

  /// Schedules a sync shortly after the user stops editing.
  void noteLocalChange() {
    _editTimer?.cancel();
    _editTimer = Timer(editDelay, syncNow);
  }

  Future<void> syncNow() => _running ??= _run().whenComplete(() => _running = null);

  void dispose() {
    _timer?.cancel();
    _editTimer?.cancel();
  }

  Future<void> _run() async {
    final config = await settings();
    final last = await _store.readMeta<int>(_lastSyncedKey);
    if (!config.complete) {
      if (_timer != null) await _purgeExpiredTrash();
      status.value = SyncStatus(SyncPhase.off, lastSyncedAt: last);
      return;
    }
    status.value = SyncStatus(SyncPhase.syncing, lastSyncedAt: last);
    try {
      final backend = backendFactory(config);
      final affected = ChangedFolders();
      final notice = await backend.writeNotice();
      if (notice == null) await _push(backend, affected);
      await _pull(backend, affected, readOnly: notice != null);
      // Pull first so a remote restore can win before a local expiry.
      await _purgeExpiredTrash();
      final now = DateTime.now().millisecondsSinceEpoch;
      await _store.writeMeta(_lastSyncedKey, now);
      status.value = SyncStatus(
        notice == null ? SyncPhase.idle : SyncPhase.readOnly,
        lastSyncedAt: now,
        notice: notice,
        hasLockRecoveries: await _store.hasLockRecoveries(),
        hasLocalCopies: await _store.hasLocalSyncCopies(),
      );
    } on SyncException catch (e) {
      status.value = SyncStatus(
        SyncPhase.failed,
        lastSyncedAt: last,
        error: e.message,
        hasLockRecoveries: await _store.hasLockRecoveries(),
      );
    } catch (e) {
      // A bad address or an unexpected reply must not leave the status stuck
      // on syncing or crash the timer.
      status.value = SyncStatus(SyncPhase.failed, lastSyncedAt: last, error: '$e');
    }
  }

  Future<void> _push(SyncBackend backend, ChangedFolders affected) async {
    final pending = await _store.pendingChanges();
    if (backend is RotationSyncBackend) {
      final index = pending.indexWhere(
        (record) => record.key == notePasswordSyncKey && record.data['previousRevisions'] != null,
      );
      if (index >= 0) {
        final check = pending.removeAt(index);
        // The server still counts these notes as locked under the old
        // password. Send their authenticated unlocks and tombstones first.
        final unlocks = pending.where((record) => record.unlockBase != null).toList();
        await _pushRecords(backend, unlocks, affected);
        pending.removeWhere((record) => record.unlockBase != null);
        final revision = (check.data['check'] as Map)['salt'] as String;
        final notes = pending
            .where(
              (record) =>
                  record.key.kind == SyncKind.note &&
                  (record.data['lock'] as Map?)?[lockRevisionKey] == revision,
            )
            .toList();
        try {
          await backend.rotatePassword(check, notes);
        } on SyncRotationConflict {
          await _rejectRotation(backend, check, affected);
          rethrow;
        }
        await _store.markSynced(check.key, check.updatedAt, acceptedRevision: revision);
      }
    }
    await _pushRecords(backend, pending, affected);
  }

  Future<void> _pushRecords(
    SyncBackend backend,
    List<SyncRecord> pending,
    ChangedFolders affected,
  ) async {
    for (var i = 0; i < pending.length; i += _pushBatch) {
      final batch = pending.sublist(i, (i + _pushBatch).clamp(0, pending.length));
      final result = await backend.push(batch);
      for (final accepted in result.accepted) {
        final submitted = batch.firstWhere((record) => record.key == accepted.key);
        await _store.markSynced(
          accepted.key,
          accepted.updatedAt,
          acceptedRevision: (submitted.data['check'] as Map?)?['salt'] as String?,
          acceptedLock: submitted.data['lock'] as Map?,
        );
      }
      await _store.applyRemote(
        result.newer,
        reconcileAfterPull: affected,
        rejectedLocks: batch.where((record) => result.rejectedLocks.contains(record.key)),
        rejectedPlaintext: result.rejectedPlaintext,
      );
    }
  }

  Future<void> _rejectRotation(
    SyncBackend backend,
    SyncRecord submitted,
    ChangedFolders affected,
  ) async {
    final first = await backend.pull('', rewind: true);
    for (final remote in first.records.where((record) => record.key == notePasswordSyncKey)) {
      await _store.writeMeta(_cursorKey, '');
      if (!await _store.rejectPasswordRotation(submitted, remote)) return;
      await _pull(backend, affected, readOnly: false);
      throw const SyncException(
        'The server password is active again. Use Note Lock to recover local changes '
        'with the attempted new password.',
      );
    }
  }

  Future<void> _pull(SyncBackend backend, ChangedFolders affected, {required bool readOnly}) async {
    var cursor = await _store.readMeta<String>(_cursorKey) ?? '';
    var first = true;
    PullPage page;
    do {
      page = await backend.pull(cursor, rewind: first);
      first = false;
      await _store.applyRemote(
        page.records,
        reconcileAfterPull: affected,
        preservePending: readOnly,
      );
      cursor = page.cursor;
    } while (page.hasMore);
    // A note and its recovered folder can arrive on different pages.
    await _store.reconcileFolders(affected);
    if (!readOnly) await _store.writeMeta(_cursorKey, cursor);
  }
}
