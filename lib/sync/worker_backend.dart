import 'dart:async';
import 'dart:convert';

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

  static const _protocolVersion = 3;
  static const _upgradeNotice = 'Sync is read-only. Update the sync Worker to upload changes.';

  final Uri endpoint;
  final String token;
  final http.Client _client;
  final Duration requestTimeout;
  final Duration retryDelay;
  bool _canPush = false;

  @override
  Future<String?> writeNotice() async {
    _canPush = false;
    final health = await _send(_client.get(_uri('v1/health'), headers: _headers));
    final protocol = health['protocolVersion'];
    _canPush = protocol is int && protocol >= _protocolVersion;
    return _canPush ? null : _upgradeNotice;
  }

  @override
  Future<PullPage> pull(String cursor, {required bool rewind}) async {
    final body = await _send(
      _client.get(
        _uri('v1/pull', {'since': cursor, 'lock': '1', if (rewind) 'rewind': '1'}),
        headers: _headers,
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
    if (!_canPush) throw const SyncException(_upgradeNotice);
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
    if (!_canPush) throw const SyncException(_upgradeNotice);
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
      final abort = Completer<void>();
      final request = http.AbortableRequest('POST', _uri(path), abortTrigger: abort.future)
        ..headers.addAll({..._headers, 'content-type': 'application/json'})
        ..body = body;
      try {
        return await _send(_client.send(request).then(http.Response.fromStream), abort: abort);
      } on SyncException catch (error) {
        if (!error.retryable || attempt == 2) rethrow;
        await Future<void>.delayed(retryDelay * (1 << attempt));
      }
    }
  }

  Map<String, String> get _headers => {'authorization': 'Bearer $token'};

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = endpoint.path.endsWith('/') ? endpoint.path : '${endpoint.path}/';
    return endpoint.replace(path: '$base$path', queryParameters: query);
  }

  Future<Map<String, Object?>> _send(
    Future<http.Response> request, {
    Completer<void>? abort,
  }) async {
    final http.Response response;
    try {
      response = await request.timeout(requestTimeout);
    } on TimeoutException {
      abort?.complete();
      throw const SyncException('The sync server took too long to respond.', retryable: true);
    } on http.ClientException catch (e) {
      throw SyncException('Could not reach the sync server: $e', retryable: true);
    } on Exception catch (e) {
      throw SyncException('Could not reach the sync server: $e');
    }
    if (response.statusCode == 401) {
      throw const SyncException('The sync token was rejected.', unauthorized: true);
    }
    if (response.statusCode == 409) {
      throw SyncRotationConflict((jsonDecode(response.body) as Map)['error'] as String);
    }
    if (response.statusCode != 200) {
      throw SyncException(
        'Sync server error ${response.statusCode}.',
        retryable: const {429, 502, 503, 504}.contains(response.statusCode),
      );
    }
    try {
      return Map<String, Object?>.from(jsonDecode(response.body) as Map);
    } on FormatException {
      throw const SyncException('The sync server sent a reply Raynotes cannot read.');
    }
  }
}
