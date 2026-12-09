import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../data/blobs/binary_ref.dart';
import '../data/blobs/blob_store.dart';
import '../data/blobs/document_binaries.dart';
import '../data/store.dart';
import '../data/sync_record.dart';
import 'sync_backend.dart';

Set<String> recordBlobIds(SyncRecord record) {
  if (record.key.kind != SyncKind.note || record.data['lock'] != null) return const {};
  final document = record.data['document'];
  if (document is! Map<String, Object?>) return const {};
  return noteBlobIds(document);
}

/// Owns the durable download queue and shares in-flight fetches with the resolver.
class BlobDownloads {
  BlobDownloads(
    this._store,
    this._blobs,
    this.backend,
    this.endpoint,
    this.token, {
    required this._onAvailable,
  });

  final NotesStore _store;
  final Future<BlobStore?>? _blobs;
  final SyncBackend backend;
  final String endpoint;
  final String token;
  final void Function(String id) _onAvailable;

  final _fetches = <String, Future<Uint8List?>>{};
  Future<String?>? _checking;
  bool _ready = false;
  bool _disposed = false;
  bool _paused = false;
  bool _draining = false;
  bool _requested = false;
  int _retrySeconds = 1;
  Timer? _retry;

  Future<String?> checkProtocol({bool refresh = false}) {
    if (_checking case final pending?) return pending;
    if (_ready && !refresh) return Future.value();
    _ready = false;
    return _checking = backend
        .writeNotice()
        .then((notice) {
          _ready = notice == null && !_disposed;
          return notice;
        })
        .whenComplete(() => _checking = null);
  }

  Future<void> enqueue(Set<String> ids) async {
    if (ids.isEmpty) return;
    final blobs = await _blobs;
    final missing = <String>{
      for (final id in ids)
        if (blobs == null || !await blobs.has('${BinaryRef.prefix}$id')) id,
    };
    if (missing.isEmpty) return;
    await _store.updateBlobDownloads(endpoint, add: missing);
  }

  Future<Uint8List?> fetch(String id) => _fetches.putIfAbsent(
    id,
    () => _fetch(id).whenComplete(() {
      _fetches.remove(id);
    }),
  );

  Future<Uint8List?> _fetch(String id) async {
    final blobs = await _blobs;
    if (blobs == null || _disposed) return null;
    final ref = '${BinaryRef.prefix}$id';
    final local = await blobs.get(ref);
    if (local != null) return local;
    if (await checkProtocol() != null || _disposed) return null;
    final bytes = await backend.download(id);
    if (bytes == null) return null;
    if (await blobIdFor(bytes) != id) {
      throw const SyncException('A downloaded file did not match its blob ID.');
    }
    await blobs.put(bytes);
    _onAvailable(id);
    return bytes;
  }

  void pause() => _paused = true;

  void resume() {
    _paused = false;
    _start();
  }

  void _start() {
    if (_disposed || _paused || _retry != null) return;
    if (_draining) {
      _requested = true;
      return;
    }
    _draining = true;
    unawaited(_drain());
  }

  Future<void> _drain() async {
    var failed = false;
    try {
      if (await _blobs == null || !_ready || _disposed) return;
      final pending = await _store.pendingBlobDownloads(endpoint);
      final completed = <String>{};
      var next = 0;
      Future<void> worker() async {
        while (!_disposed && !_paused && next < pending.length) {
          final id = pending[next++];
          try {
            if (await fetch(id) != null) {
              completed.add(id);
            } else {
              failed = true;
            }
          } catch (_) {
            failed = true;
          }
        }
      }

      await Future.wait([worker(), worker()]);
      if (!_disposed && completed.isNotEmpty) {
        await _store.updateBlobDownloads(endpoint, remove: completed);
      }
    } catch (_) {
      failed = true;
    } finally {
      _draining = false;
      final requested = _requested;
      _requested = false;
      if (!_disposed && failed) {
        _retry = Timer(Duration(seconds: _retrySeconds), () {
          _retry = null;
          _start();
        });
        _retrySeconds = math.min(_retrySeconds * 2, 60);
      } else if (!_disposed) {
        _retrySeconds = 1;
        if (requested) _start();
      }
    }
  }

  void invalidateProtocol() => _ready = false;

  void dispose() {
    _disposed = true;
    _retry?.cancel();
  }
}
