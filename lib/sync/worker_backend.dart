import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../data/sync_record.dart';
import 'sync_backend.dart';

/// Talks to the Raynotes sync Worker (see `worker/`), which stores records in R2.
class WorkerSyncBackend implements RotationSyncBackend {
  WorkerSyncBackend({
    required this.endpoint,
    required this.token,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 25),
    this.retryDelay = const Duration(seconds: 1),
  }) : _client = client ?? http.Client();

  static const _protocolVersion = 4;
  static const _missingBatch = 500;

  final Uri endpoint;
  final String token;
  final http.Client _client;
  final Duration requestTimeout;
  final Duration retryDelay;
  bool _canPush = false;

  @override
  Future<String?> writeNotice() async {
    _canPush = false;
    final health = _json(await _request('GET', 'v1/health'));
    final protocol = health['protocolVersion'];
    if (protocol is! int || protocol < _protocolVersion) throw const SyncServerUpdateRequired();
    _canPush = true;
    return null;
  }

  @override
  Future<Set<String>> missing(Set<String> ids) async {
    final missing = <String>{};
    final ordered = ids.toList();
    for (var start = 0; start < ordered.length; start += _missingBatch) {
      final batch = ordered.skip(start).take(_missingBatch).toList();
      final response = await _request(
        'POST',
        'v4/blobs/missing',
        jsonBody: jsonEncode({'ids': batch}),
      );
      final result = _json(response)['missing'];
      if (result is! List || result.any((id) => !ids.contains(id))) throw _unreadableReply;
      missing.addAll(result.cast<String>());
    }
    return missing;
  }

  @override
  Future<void> upload(String id, Uint8List bytes) async {
    await _request('PUT', 'v4/blobs/$id', bytes: bytes, success: 204);
  }

  @override
  Future<Uint8List?> download(String id) async {
    final response = await _request('GET', 'v4/blobs/$id', allowMissing: true);
    return response.statusCode == 404 ? null : response.bodyBytes;
  }

  @override
  Future<PullPage> pull(String cursor, {required bool rewind}) async {
    final body = _json(
      await _request(
        'GET',
        'v1/pull',
        query: {'since': cursor, 'lock': '1', if (rewind) 'rewind': '1'},
      ),
    );
    return PullPage(
      records: [
        if (body['passwordCheck'] case final Map check)
          SyncRecord.fromJson(Map<String, Object?>.from(check)),
        for (final r in body['records'] as List)
          SyncRecord.fromJson(Map<String, Object?>.from(r as Map)),
      ],
      cursor: body['cursor'] as String,
      hasMore: body['hasMore'] as bool,
    );
  }

  @override
  Future<PushResult> push(List<SyncRecord> records) async {
    if (!_canPush) throw const SyncServerUpdateRequired();
    final body = await _pushWithRetry(
      'v2/push',
      jsonEncode({'records': records.map((r) => r.toJson()).toList()}),
    );
    return PushResult(
      rejectedLocks: {
        for (final key in (body['rejectedLocks'] as List? ?? const []))
          SyncKey.parse(key as String),
      },
      rejectedPlaintext: {
        for (final key in (body['rejectedPlaintext'] as List? ?? const []))
          SyncKey.parse(key as String),
      },
      accepted: [
        for (final a in body['accepted'] as List)
          (key: SyncKey.parse((a as Map)['key'] as String), updatedAt: a['updatedAt'] as int),
      ],
      newer: [
        for (final r in body['newer'] as List)
          SyncRecord.fromJson(Map<String, Object?>.from(r as Map)),
      ],
    );
  }

  @override
  Future<void> rotatePassword(SyncRecord check, List<SyncRecord> notes) async {
    if (!_canPush) throw const SyncServerUpdateRequired();
    const batchSize = 50;
    final attempt = const Uuid().v4().replaceAll('-', '');
    final header = {'attempt': attempt, 'check': check.toJson()};
    for (var start = 0; start < notes.length; start += batchSize) {
      await _pushWithRetry(
        'v3/rotate',
        jsonEncode({
          ...header,
          'records': notes.skip(start).take(batchSize).map((note) => note.toJson()).toList(),
        }),
      );
    }
    await _pushWithRetry(
      'v3/rotate',
      jsonEncode({...header, 'keys': notes.map((note) => note.key.toString()).toList()}),
    );
  }

  Future<Map<String, Object?>> _pushWithRetry(String path, String body) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await _request(
          'POST',
          path,
          jsonBody: body,
          rotation: path == 'v3/rotate',
        );
        return _json(response);
      } on SyncException catch (error) {
        if (!error.retryable || attempt == 2) rethrow;
        await Future<void>.delayed(retryDelay * (1 << attempt));
      }
    }
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = endpoint.path.endsWith('/') ? endpoint.path : '${endpoint.path}/';
    return endpoint.replace(path: '$base$path', queryParameters: query);
  }

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, String>? query,
    String? jsonBody,
    Uint8List? bytes,
    int success = 200,
    bool allowMissing = false,
    bool rotation = false,
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(method, _uri(path, query), abortTrigger: abort.future)
      ..headers.addAll({
        'authorization': 'Bearer $token',
        'X-Raynotes-Protocol': '$_protocolVersion',
      });
    if (jsonBody != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonBody;
    }
    if (bytes != null) {
      request.headers['content-type'] = 'application/octet-stream';
      request.bodyBytes = bytes;
    }
    final http.Response response;
    try {
      response = await _client.send(request).then(http.Response.fromStream).timeout(requestTimeout);
    } on TimeoutException {
      abort.complete();
      throw const SyncException('The sync server took too long to respond.', retryable: true);
    } on http.ClientException catch (e) {
      throw SyncException('Could not reach the sync server: $e', retryable: true);
    } on Exception catch (e) {
      throw SyncException('Could not reach the sync server: $e');
    }
    if (response.statusCode == 401) {
      throw const SyncException('The sync token was rejected.', unauthorized: true);
    }
    if (response.statusCode == 426) throw const SyncClientUpdateRequired();
    if (rotation && response.statusCode == 409) {
      throw SyncRotationConflict(_json(response)['error'] as String);
    }
    if (response.statusCode == success || (allowMissing && response.statusCode == 404)) {
      return response;
    }
    throw SyncException(
      'Sync server error ${response.statusCode}.',
      retryable: const {429, 502, 503, 504}.contains(response.statusCode),
    );
  }

  static const _unreadableReply = SyncException(
    'The sync server sent a reply Raynotes cannot read.',
  );

  Map<String, Object?> _json(http.Response response) {
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is Map<String, Object?>) return body;
    } on FormatException {
      throw _unreadableReply;
    }
    throw _unreadableReply;
  }
}
