import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/sync_record.dart';
import 'sync_backend.dart';

/// Talks to the Raynotes sync Worker (see `worker/`), which stores records in R2.
class WorkerSyncBackend implements SyncBackend {
  WorkerSyncBackend({required this.endpoint, required this.token, http.Client? client})
    : _client = client ?? http.Client();

  final Uri endpoint;
  final String token;
  final http.Client _client;

  @override
  Future<PullPage> pull(String cursor, {required bool rewind}) async {
    final body = await _send(
      _client.get(
        _uri('v1/pull', {
          'since': cursor,
          if (rewind) ...{'rewind': '1', 'lock': '1'},
        }),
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
    final body = await _send(
      _client.post(
        _uri('v1/push'),
        headers: {..._headers, 'content-type': 'application/json'},
        body: jsonEncode({'records': records.map((r) => r.toJson()).toList()}),
      ),
    );
    return PushResult(
      rejectedLocks: {
        for (final key in (body['rejectedLocks'] as List? ?? const []))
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

  Map<String, String> get _headers => {'authorization': 'Bearer $token'};

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = endpoint.path.endsWith('/') ? endpoint.path : '${endpoint.path}/';
    return endpoint.replace(path: '$base$path', queryParameters: query);
  }

  Future<Map<String, Object?>> _send(Future<http.Response> request) async {
    final http.Response response;
    try {
      response = await request;
    } on Exception catch (e) {
      throw SyncException('Could not reach the sync server: $e');
    }
    if (response.statusCode == 401) {
      throw const SyncException('The sync token was rejected.', unauthorized: true);
    }
    if (response.statusCode != 200) {
      throw SyncException('Sync server error ${response.statusCode}.');
    }
    try {
      return Map<String, Object?>.from(jsonDecode(response.body) as Map);
    } on FormatException {
      throw const SyncException('The sync server sent a reply Raynotes cannot read.');
    }
  }
}
