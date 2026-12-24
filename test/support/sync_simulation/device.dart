import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:raynotes/data/blobs/binary_ref.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_gc.dart';
import 'package:raynotes/data/blobs/blob_migration.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/sync/worker_backend.dart';
import 'package:sembast/sembast_memory.dart';

import 'step.dart';

const simulatedToken = 'simulated-token';

/// Thrown from the storage of a device whose app was killed.
class AppKilled implements Exception {
  const AppKilled();
}

/// An installed copy of Raynotes: the real store, lock, blob files and sync engine. Only its
/// clock, its network and the moment it gets killed belong to the simulation.
class SimulatedDevice {
  SimulatedDevice(this.name, {required this.now, required this._directory});

  final String name;

  /// This device's own clock, which can be ahead of the others.
  final int Function() now;
  final Directory _directory;
  final _databases = newDatabaseFactoryMemory();

  late final network = SimulatedNetwork(this);
  late NotesStore store;
  late SyncEngine sync;
  late NoteLocker locker;
  late BlobStore blobs;

  bool killed = false;
  int? _killAtCommit;

  Future<void> open(String endpoint) async {
    killed = false;
    network.reset();
    final db = await _databases.openDatabase(name);
    _watchCommits(db);
    blobs = _DatedBlobStore(await FileBlobStore.open(_directory), _directory, now);
    store = await NotesStore.open(
      db,
      now: now,
      binaries: BinaryResolver(store: Future.value(blobs), fetchBlob: (id) => sync.fetchBlob(id)),
    );
    sync = SyncEngine(
      store,
      blobs: Future.value(blobs),
      backendFactory: (settings) => WorkerSyncBackend(
        endpoint: Uri.parse(settings.endpoint),
        token: settings.token,
        client: network,
        retryDelay: Duration.zero,
      ),
    );
    locker = NoteLocker(iterations: 1);
    await BlobMigration(store, blobs).run();
    if (!(await sync.settings()).complete) {
      await store.writeMetaEntries({'sync.endpoint': endpoint, 'sync.token': simulatedToken});
    }
  }

  /// Ends the app and starts it again from what reached its storage.
  Future<void> reopen(String endpoint) async {
    await close();
    await open(endpoint);
  }

  Future<void> close() async {
    killed = true;
    sync.dispose();
    locker.dispose();
    await store.close();
  }

  void killAtCommit(int commit) => _killAtCommit = commit;

  void cancelKill() => _killAtCommit = null;

  /// Runs a sync and waits for the photo downloads it started.
  Future<void> syncNow() async {
    await sync.syncNow();
    await downloadsFinished();
  }

  /// The app downloads photos after a sync has ended, and retries a failed one a second later.
  Future<void> downloadsFinished() async {
    final waited = Stopwatch()..start();
    while (!killed && !network.offline && waited.elapsed < const Duration(seconds: 3)) {
      await network.settled();
      if ((await store.pendingBlobDownloads((await sync.settings()).endpoint)).isEmpty) return;
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  Future<void> collectGarbage() =>
      BlobGc(store, blobs, now: () => DateTime.fromMillisecondsSinceEpoch(now())).run();

  void _watchCommits(Database db) {
    Transaction? current;
    void onCommit(Transaction txn) {
      if (killed) throw const AppKilled();
      if (identical(txn, current)) return;
      current = txn;
      if (_killAtCommit case final left?) {
        _killAtCommit = left > 1 ? left - 1 : null;
        if (left > 1) return;
        killed = true;
        throw const AppKilled();
      }
    }

    for (final name in ['notes', 'folders', 'lockRecoveries']) {
      stringMapStoreFactory.store(name).addOnChangesListener(db, (txn, _) => onCommit(txn));
    }
    for (final name in ['syncedNoteMacs', 'syncUnlockBases']) {
      StoreRef<String, String>(name).addOnChangesListener(db, (txn, _) => onCommit(txn));
    }
    StoreRef<String, List<Object?>>('syncLockUploads')
        .addOnChangesListener(db, (txn, _) => onCommit(txn));
    for (final name in ['pending', 'syncServerLockVersions']) {
      StoreRef<String, int>(name).addOnChangesListener(db, (txn, _) => onCommit(txn));
    }
    StoreRef<String, Object?>('meta').addOnChangesListener(db, (txn, _) => onCommit(txn));
  }
}

/// Real blob files whose age follows the simulated clock.
class _DatedBlobStore implements BlobStore {
  _DatedBlobStore(this._files, this._directory, this._now);

  final FileBlobStore _files;
  final Directory _directory;
  final int Function() _now;

  @override
  Future<String> put(Uint8List bytes) async {
    final ref = await _files.put(bytes);
    final file = File('${_directory.path}/blobs/${BinaryRef.idOf(ref)}');
    await file.setLastModified(DateTime.fromMillisecondsSinceEpoch(_now()));
    return ref;
  }

  @override
  Future<Uint8List?> get(String ref) => _files.get(ref);

  @override
  Future<bool> has(String ref) => _files.has(ref);

  @override
  Future<void> delete(String ref) => _files.delete(ref);

  @override
  Future<void> deleteIfOlderThan(String ref, DateTime cutoff) =>
      _files.deleteIfOlderThan(ref, cutoff);

  @override
  Future<List<String>> list() => _files.list();
}

/// Carries one device's real HTTP requests to the simulated Worker and breaks one on demand.
class SimulatedNetwork extends http.BaseClient {
  SimulatedNetwork(this._device);

  static final _http = http.Client();

  final SimulatedDevice _device;
  final _undelivered = <http.Request>[];
  Future<void> Function(Step step)? runMeanwhile;
  int Function()? serverNow;
  Fault? _fault;
  int _requests = 0;
  int _active = 0;
  bool _lateWrite = false;
  bool offline = false;

  /// Requests that asked the server to store something, since the last [reset].
  int pushes = 0;

  void reset([Fault? fault]) {
    _fault = fault;
    _requests = 0;
    offline = false;
    pushes = 0;
  }

  Future<void> settled() async {
    for (var quiet = 0; quiet < 5; quiet++) {
      await Future<void>.delayed(Duration.zero);
      if (_active > 0) quiet = -1;
    }
  }

  /// Delivers what is still held back: second copies of requests, and a dead writer's last call.
  Future<void> deliverLate(Uri endpoint) async {
    if (_lateWrite) await _landLateWrite(endpoint);
    for (final request in _undelivered.toList()) {
      await (await _deliver(request)).stream.drain<void>();
    }
    _undelivered.clear();
  }

  static Future<void> control(Uri endpoint, String command, [Object? body]) async {
    final uri = endpoint.replace(path: '${endpoint.path}/_sim/$command');
    await _http.post(uri, body: jsonEncode(body));
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    _active++;
    try {
      return await _send(request as http.Request);
    } finally {
      _active--;
    }
  }

  Future<http.StreamedResponse> _send(http.Request request) async {
    final number = ++_requests;
    if (request.url.path.endsWith('/push') || request.url.path.endsWith('/rotate')) pushes++;
    if (offline || _device.killed) throw http.ClientException('offline');
    final fault = _fault;
    if (fault == null || fault.at != number) {
      final response = await _deliver(request);
      if (_lateWrite) await _landLateWrite(_endpointOf(request.url));
      return response;
    }
    switch (fault.kind) {
      case FaultKind.requestLost:
        throw http.ClientException('request lost');
      case FaultKind.replyLost:
        await _deliver(request);
        throw http.ClientException('reply lost');
      case FaultKind.disconnect:
        await _deliver(request);
        offline = true;
        throw http.ClientException('connection lost');
      case FaultKind.killApp:
        await _deliver(request);
        _device.killed = true;
        throw http.ClientException('app killed');
      case FaultKind.repeat:
        await _deliver(request);
        return _deliver(request);
      case FaultKind.repeatLate:
        _undelivered.add(request);
        return _deliver(request);
      case FaultKind.serverCrash:
        await control(_endpointOf(request.url), 'crash', {'at': fault.detail, 'mode': 'after'});
        return _deliver(request);
      case FaultKind.serverCrashLate:
        await control(_endpointOf(request.url), 'crash', {'at': fault.detail, 'mode': 'late'});
        _lateWrite = true;
        return _deliver(request);
      case FaultKind.meanwhile:
        await runMeanwhile!(fault.meanwhile!);
        return _deliver(request);
      case FaultKind.killAtCommit:
        return _deliver(request);
    }
  }

  /// The dead writer's call reaches R2 after the next request has run on a new writer.
  Future<void> _landLateWrite(Uri endpoint) async {
    _lateWrite = false;
    await control(endpoint, 'land');
  }

  Uri _endpointOf(Uri url) => url.replace(path: '/${url.pathSegments.first}', query: '');

  Future<http.StreamedResponse> _deliver(http.Request request) => _http.send(
    http.Request(request.method, request.url)
      ..headers.addAll({...request.headers, 'x-sim-now': '${serverNow!()}'})
      ..bodyBytes = request.bodyBytes,
  );
}
