import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:raynotes/data/blobs/binary_ref.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_gc.dart';
import 'package:raynotes/data/blobs/blob_migration.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/data/sync_record.dart';
import 'package:raynotes/sync/sync_backend.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/sync/worker_backend.dart';
import 'package:sembast/sembast_io.dart';
import 'package:sembast/sembast_memory.dart';

/// An in-memory server with the same rules as the Worker: the newer
/// `updatedAt` wins, and every stored write gets a rising revision.
class FakeServer implements SyncBackend {
  final records = <String, ({SyncRecord record, int rev})>{};
  int _rev = 0;
  int pageSize = 2;
  final blobs = <String, Uint8List>{};
  final blobCalls = <String>[];
  Future<Uint8List?> Function(String id)? onDownload;
  Future<void> Function(String id)? onUpload;
  Future<void> Function()? onPush;

  /// Stores the next push or rotation and loses its reply.
  bool loseReply = false;

  void _reply() {
    if (!loseReply) return;
    loseReply = false;
    throw const SyncException('The reply was lost.');
  }

  @override
  Future<Set<String>> missing(Set<String> ids) async {
    blobCalls.add('missing ${ids.join(' ')}');
    return ids.difference(blobs.keys.toSet());
  }

  @override
  Future<void> upload(String id, Uint8List bytes) async {
    blobCalls.add('upload $id');
    await onUpload?.call(id);
    blobs[id] = bytes;
  }

  @override
  Future<Uint8List?> download(String id) async {
    blobCalls.add('download $id');
    final handler = onDownload;
    return handler == null ? blobs[id] : await handler(id);
  }

  @override
  Future<String?> writeNotice() async => null;

  @override
  Future<PushResult> push(List<SyncRecord> incoming) async {
    blobCalls.add('push');
    await onPush?.call();
    final accepted = <({SyncKey key, int updatedAt})>[];
    final newer = <SyncRecord>[];
    final rejectedLocks = <SyncKey>{};
    final rejectedPlaintext = <SyncKey>{};
    for (final record in incoming) {
      final existing = records[record.key.toString()];
      final check = records[notePasswordSyncKey.toString()]?.record;
      final revision = (check?.data['check'] as Map?)?['salt'];
      final lock = record.data['lock'] as Map?;
      final existingLock = existing?.record.data['lock'] as Map?;
      final nextRevision = (record.data['check'] as Map?)?['salt'];
      if (existing != null &&
          lock == null &&
          existingLock != null &&
          record.unlockBase != existingLock['mac']) {
        rejectedPlaintext.add(record.key);
        newer.add(existing.record);
        continue;
      }
      if ((record.key == notePasswordSyncKey &&
              revision != null &&
              nextRevision != revision &&
              record.data['previousRevision'] != revision) ||
          (lock?[lockRevisionKey] != null && lock?[lockRevisionKey] != revision) ||
          (lock?['rotationBase'] != null &&
              existingLock != null &&
              existingLock['salt'] != lock?['salt'] &&
              existingLock['mac'] != lock?['rotationBase'])) {
        rejectedLocks.add(record.key);
        if (existing != null) newer.add(existing.record);
        continue;
      }
      if (existing != null && existing.record.updatedAt > record.updatedAt) {
        newer.add(existing.record);
        continue;
      }
      final stored =
          existing?.record.updatedAt == record.updatedAt && !_same(existing!.record, record)
          ? _later(record)
          : record;
      records[record.key.toString()] = (record: stored, rev: ++_rev);
      accepted.add((key: record.key, updatedAt: record.updatedAt));
    }
    _reply();
    return PushResult(
      accepted: accepted,
      newer: newer,
      rejectedLocks: rejectedLocks,
      rejectedPlaintext: rejectedPlaintext,
    );
  }

  @override
  Future<PullPage> pull(String cursor, {required bool rewind}) async {
    final since = int.tryParse(cursor) ?? 0;
    final after =
        records.values.where((e) => e.rev > since && e.record.key != notePasswordSyncKey).toList()
          ..sort((a, b) => a.rev.compareTo(b.rev));
    final passwordCheck = records[notePasswordSyncKey.toString()]?.record;
    final page = after.take(pageSize).toList();
    return PullPage(
      records: [if (rewind && passwordCheck != null) passwordCheck, ...page.map((e) => e.record)],
      cursor: page.isEmpty ? cursor : '${page.last.rev}',
      hasMore: after.length > page.length,
    );
  }
}

bool _same(SyncRecord a, SyncRecord b) => jsonEncode(a.data) == jsonEncode(b.data);

SyncRecord _later(SyncRecord record) {
  final updatedAt = record.updatedAt + 1;
  return SyncRecord(
    key: record.key,
    updatedAt: updatedAt,
    data: {...record.data, 'updatedAt': updatedAt},
  );
}

/// A [FakeServer] that also changes the password and every locked note in one step.
class RotatingServer extends FakeServer implements RotationSyncBackend {
  @override
  Future<void> rotatePassword(SyncRecord check, List<SyncRecord> notes) async {
    const conflict = SyncRotationConflict('The locked notes changed.');
    final current = records['$notePasswordSyncKey']?.record.data;
    final salt = (current?['check'] as Map?)?['salt'];
    if (salt == (check.data['check'] as Map)['salt']) return;
    if (salt != null && check.data['previousRevision'] != salt) throw conflict;
    for (final note in notes) {
      final existing = records['${note.key}']?.record;
      final base = (note.data['lock'] as Map)['rotationBase'];
      if (existing != null &&
          (existing.updatedAt >= note.updatedAt ||
              (existing.data['lock'] as Map?)?['mac'] != base)) {
        throw conflict;
      }
    }
    for (final record in [check, ...notes]) {
      records['${record.key}'] = (record: record, rev: ++_rev);
    }
    _reply();
  }
}

class Device {
  Device(this.store, this.sync, this._db);

  final Database _db;
  final NotesStore store;
  final SyncEngine sync;

  Future<void> forgetLockVersions() => StoreRef<String, int>('syncServerLockVersions').delete(_db);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeServer server;
  var clock = 1000;
  int now() => clock;

  Future<Device> device(String name, {BlobStore? blobs}) async {
    final db = await newDatabaseFactoryMemory().openDatabase(name);
    final store = await NotesStore.open(db, now: now);
    final sync = SyncEngine(store, blobs: Future.value(blobs), backendFactory: (_) => server);
    addTearDown(() async {
      sync.dispose();
      await db.close();
    });
    await store.writeMeta('sync.endpoint', 'https://sync.test');
    await store.writeMeta('sync.token', 'secret');
    return Device(store, sync, db);
  }

  setUp(() {
    server = FakeServer();
    clock = 1000;
  });

  test('a note written on one device appears on another', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final note = await phone.store.createNote(document: noteDocumentFromLines(['From phone']));

    await phone.sync.syncNow();
    await laptop.sync.syncNow();

    final copy = await laptop.store.note(note.id);
    expect(copy!.title, 'From phone');
    expect(await phone.store.pendingChanges(), isEmpty);
    expect(phone.sync.status.value.phase, SyncPhase.idle);
  });

  test('stale plaintext edit becomes a local copy and the remote lock stays', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    final note = await phone.store.createNote(
      document: noteDocumentFromLines(['Note', 'Original']),
    );
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    await locker.configurePassword(phone.store, 'password');
    final locked = (await locker.lockNote(phone.store, note))!.note;
    await phone.sync.syncNow();

    clock += 100;
    final draft = noteDocumentFromLines(['Note', 'Local draft to keep']);
    await laptop.store.updateDocument(note.id, draft);
    await laptop.sync.syncNow();
    expect((await laptop.store.note(note.id))!.lock, locked.lock);
    expect(server.records['note/${note.id}']!.record.data['lock'], locked.lock);
    final copy = (await laptop.store.allNotes()).singleWhere(
      (candidate) => candidate.id != note.id,
    );
    expect(copy.document, draft);
    expect(laptop.sync.status.value.hasLocalCopies, isTrue);
    expect(await laptop.store.pendingChanges(), isEmpty);
    await laptop.store.updateDocument(copy.id, noteDocumentFromLines(['Keep locally']));
    await laptop.store.markAllPending();
    expect(
      (await laptop.store.pendingChanges()).map((record) => record.key.id),
      isNot(contains(copy.id)),
    );

    await phone.store.removeLock(note.id, note.document, expected: locked);
    expect((await phone.store.pendingChanges()).single.unlockBase, locked.lock!['mac']);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    expect((await laptop.store.note(note.id))!.locked, isFalse);
  });

  test('current password opens and reseals a remote edit after a partial rotation', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final author = NoteLocker(iterations: 1);
    final other = NoteLocker(iterations: 1);
    addTearDown(author.dispose);
    addTearDown(other.dispose);
    await author.configurePassword(phone.store, 'old');
    final original = await phone.store.createNote(
      document: noteDocumentFromLines(['Old locked note']),
    );
    await author.lockNote(phone.store, original);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    final old = (await laptop.store.note(original.id))!;
    final oldKey = (await other.unlock(old.lock!, 'old', store: laptop.store))!;

    expect(await author.changePassword(phone.store, 'old', 'new'), PasswordChange.changed);
    clock += 100;
    final edited = noteDocumentFromLines(['Remote edit', 'Keep this text']);
    await laptop.store.saveLocked(
      old.id,
      await other.seal(edited, oldKey),
      'Remote edit',
      expected: old,
    );
    await laptop.sync.syncNow();
    final pending = await phone.store.pendingChanges();
    await server.push(pending.where((change) => change.key == notePasswordSyncKey).toList());

    final fresh = await device('fresh');
    await fresh.sync.syncNow();
    final previousEnvelope = (await fresh.store.note(old.id))!;
    expect(await fresh.store.hasLockRecoveries(), isFalse);
    final key = (await other.unlock(previousEnvelope.lock!, 'new', store: fresh.store))!;
    expect(await other.open(previousEnvelope.lock!, key), edited);

    await phone.sync.syncNow();
    expect((await phone.store.note(old.id))!.lock, previousEnvelope.lock);
    final saved = (await other.saveEditedNote(fresh.store, previousEnvelope, edited, key))!;
    expect(
      saved.note.lock![lockRevisionKey],
      passwordRevision(await fresh.store.notePasswordState()),
    );
    await fresh.sync.syncNow();
    expect(server.records['note/${old.id}']!.record.data['lock'], saved.note.lock);
  });

  test('an old Worker pauses sync and keeps local edits pending', () async {
    final local = await device('local');
    final draft = await local.store.createNote(document: noteDocumentFromLines(['Local draft']));
    final pending = (await local.store.pendingChanges()).single;
    final calls = <String>[];
    final backend = WorkerSyncBackend(
      endpoint: Uri.parse('https://old.test'),
      token: 'secret',
      client: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        return http.Response('{"protocolVersion":3}', 200);
      }),
    );
    final sync = SyncEngine(local.store, backendFactory: (_) => backend);
    addTearDown(sync.dispose);
    await sync.syncNow();
    expect(calls, ['GET /v1/health']);
    expect(sync.status.value.phase, SyncPhase.updateServer);
    expect(sync.status.value.error, contains('Update the sync server'));
    expect((await local.store.pendingChanges()).single.toJson(), pending.toJson());
    expect((await local.store.note(draft.id))!.title, 'Local draft');
  });

  test('HTTP 426 tells the user to update Raynotes and keeps the record queued', () async {
    final local = await device('update-client');
    await local.store.createNote();
    final calls = <String>[];
    final backend = WorkerSyncBackend(
      endpoint: Uri.parse('https://sync.test'),
      token: 'secret',
      client: MockClient((request) async {
        calls.add(request.url.path);
        return request.url.path == '/v1/health'
            ? http.Response('{"protocolVersion":5}', 200)
            : http.Response('{}', 426);
      }),
    );
    final sync = SyncEngine(local.store, backendFactory: (_) => backend);
    addTearDown(sync.dispose);
    await sync.syncNow();
    expect(calls, ['/v1/health', '/v2/push']);
    expect(sync.status.value.phase, SyncPhase.updateClient);
    expect(sync.status.value.error, contains('Update Raynotes'));
    expect(await local.store.pendingChanges(), hasLength(1));
  });

  test('the Worker backend batches missing IDs and sends protocol 4 on all calls', () async {
    final ids = {for (var i = 0; i < 501; i++) i.toRadixString(16).padLeft(64, '0')};
    final batches = <List<Object?>>[];
    final calls = <String>[];
    final bytes = Uint8List.fromList([193, 0, 255]);
    final backend = WorkerSyncBackend(
      endpoint: Uri.parse('https://sync.test'),
      token: 'secret',
      client: MockClient((request) async {
        expect(request.headers['X-Raynotes-Protocol'], '4');
        expect(request.headers['authorization'], 'Bearer secret');
        final path = request.url.path;
        calls.add('${request.method} $path');
        if (path == '/v1/health') return http.Response('{"protocolVersion":4}', 200);
        if (path == '/v1/pull') {
          return http.Response('{"records":[],"cursor":"","hasMore":false}', 200);
        }
        if (path == '/v2/push') return http.Response('{"accepted":[],"newer":[]}', 200);
        if (path == '/v3/rotate') return http.Response('{}', 200);
        if (path == '/v4/blobs/missing') {
          final batch = ((jsonDecode(request.body) as Map)['ids'] as List).cast<Object?>();
          batches.add(batch);
          return http.Response(
            jsonEncode({
              'missing': [batch.first],
            }),
            200,
          );
        }
        if (request.method == 'PUT') {
          expect(request.bodyBytes, bytes);
          return http.Response('', 204);
        }
        return path.endsWith(ids.first) ? http.Response.bytes(bytes, 200) : http.Response('', 404);
      }),
    );
    await backend.writeNotice();
    expect(await backend.missing(ids), {ids.first, ids.last});
    expect(batches.map((batch) => batch.length), [500, 1]);
    expect(batches.expand((batch) => batch), ids.toList());
    await backend.upload(ids.first, bytes);
    expect(await backend.download(ids.first), bytes);
    expect(await backend.download(ids.last), isNull);
    await backend.pull('', rewind: true);
    await backend.push(const []);
    await backend.rotatePassword(
      const SyncRecord(key: notePasswordSyncKey, updatedAt: 1, data: {}),
      const [],
    );
    expect(calls, [
      'GET /v1/health',
      'POST /v4/blobs/missing',
      'POST /v4/blobs/missing',
      'PUT /v4/blobs/${ids.first}',
      'GET /v4/blobs/${ids.first}',
      'GET /v4/blobs/${ids.last}',
      'GET /v1/pull',
      'POST /v2/push',
      'POST /v3/rotate',
    ]);
  });

  test('push retries a timeout and a busy response with the same versioned request', () async {
    final pushes = <http.Request>[];
    final stalled = Completer<http.Response>();
    final backend = WorkerSyncBackend(
      endpoint: Uri.parse('https://sync.test'),
      token: 'secret',
      requestTimeout: const Duration(milliseconds: 30),
      retryDelay: const Duration(milliseconds: 2),
      client: MockClient((request) async {
        if (request.method == 'GET') return http.Response('{"protocolVersion":4}', 200);
        pushes.add(request);
        if (pushes.length == 1) return stalled.future;
        if (pushes.length == 2) return http.Response('{}', 503);
        return http.Response('{"accepted":[],"newer":[]}', 200);
      }),
    );
    expect(await backend.writeNotice(), isNull);
    await backend.push(const []);
    stalled.complete(http.Response('{}', 503));
    expect(pushes, hasLength(3));
    expect(pushes.map((request) => request.url.path).toSet(), {'/v2/push'});
    expect(pushes.map((request) => request.body).toSet(), {'{"records":[]}'});
  });

  test('a retried partial push drains the outbox and keeps the same submitted versions', () async {
    final local = await device('partial-push');
    final first = await local.store.createNote(document: noteDocumentFromLines(['First']));
    final second = await local.store.createNote(document: noteDocumentFromLines(['Second']));
    final sent = <String>[];
    final landed = <String, int>{};
    final backend = WorkerSyncBackend(
      endpoint: Uri.parse('https://sync.test'),
      token: 'disposable',
      retryDelay: Duration.zero,
      client: MockClient((request) async {
        if (request.url.path == '/v1/health') return http.Response('{"protocolVersion":4}', 200);
        if (request.url.path == '/v1/pull') {
          return http.Response('{"records":[],"cursor":"","hasMore":false}', 200);
        }
        sent.add(request.body);
        final records = (jsonDecode(request.body) as Map)['records'] as List;
        if (sent.length == 1) {
          landed[records.first['key'] as String] = records.first['updatedAt'] as int;
          return http.Response('{}', 503);
        }
        for (final record in records) {
          landed.putIfAbsent(record['key'] as String, () => record['updatedAt'] as int);
        }
        return http.Response(
          jsonEncode({
            'accepted': [
              for (final record in records)
                {'key': record['key'], 'updatedAt': record['updatedAt']},
            ],
            'newer': [],
          }),
          200,
        );
      }),
    );
    final sync = SyncEngine(local.store, backendFactory: (_) => backend);
    addTearDown(sync.dispose);
    await sync.syncNow();
    expect(sent, hasLength(2));
    expect(sent[0], sent[1]);
    expect(landed, {'note/${first.id}': first.updatedAt, 'note/${second.id}': second.updatedAt});
    expect(await local.store.pendingChanges(), isEmpty);
    expect(sync.status.value.phase, SyncPhase.idle);
  });

  test('acknowledges completed batches and keeps edits made during upload queued', () async {
    final local = await device('edit-during-push');
    for (var i = 0; i < 101; i++) {
      await local.store.createNote(document: noteDocumentFromLines(['Original']));
    }
    final initial = await local.store.pendingChanges();
    final editedId = initial.first.key.id;
    var requests = 0;
    server.onPush = () async {
      if (++requests == 1) {
        await local.store.updateDocument(editedId, noteDocumentFromLines(['New edit']));
      } else {
        throw const SyncException('Interrupted');
      }
    };

    await local.sync.syncNow();

    expect(local.sync.status.value.phase, SyncPhase.failed);
    expect(server.records[initial.first.key.toString()]!.record.updatedAt, initial.first.updatedAt);
    final outstanding = await local.store.pendingChanges();
    expect(outstanding.map((record) => record.key), [initial.first.key, initial.last.key]);
    expect(outstanding.first.updatedAt, greaterThan(initial.first.updatedAt));

    server.onPush = null;
    await local.sync.syncNow();
    expect(await local.store.pendingChanges(), isEmpty);
    expect(server.records[initial.first.key.toString()]!.record.data['title'], 'New edit');
  });

  Future<Directory> scratch() async {
    final dir = await Directory.systemTemp.createTemp('raynotes-sync-');
    addTearDown(() => dir.delete(recursive: true));
    return dir;
  }

  test('migration leaves the server inline until a user edit uploads the photo', () async {
    final blobs = await FileBlobStore.open(await scratch());
    final local = await device('migrate-blobs', blobs: blobs);
    final bytes = fixtureBytes(1);
    final note = await local.store.createNote(document: imageDocument([base64Encode(bytes)]));
    final key = 'note/${note.id}';
    await local.sync.syncNow();
    expect(server.records[key]!.record.data['document'], note.document);
    expect(await local.store.pendingChanges(), isEmpty);

    expect(await BlobMigration(local.store, blobs).run(), isTrue);
    server.blobCalls.clear();
    await local.sync.syncNow();

    final id = await blobIdFor(bytes);
    final migrated = (await local.store.note(note.id))!;
    expect(migrated.updatedAt, note.updatedAt);
    expect(migrated.document, imageDocument(['rnblob:$id']));
    expect(server.blobCalls, isEmpty);
    expect(server.records[key]!.record.data['document'], note.document);
    expect(await local.store.pendingChanges(), isEmpty);

    final editedDocument = imageDocument(['rnblob:$id']);
    final children = (editedDocument['document'] as Map)['children'] as List;
    children.add({
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': 'Edited'},
        ],
      },
    });
    final edited = (await local.store.updateDocument(note.id, editedDocument))!;
    await local.sync.syncNow();

    expect(server.blobCalls, ['missing $id', 'upload $id', 'push']);
    expect(server.blobs[id], bytes);
    expect(server.records[key]!.record.updatedAt, edited.updatedAt);
    expect(server.records[key]!.record.data['document'], editedDocument);
    expect(await local.store.pendingChanges(), isEmpty);
  }, skip: !blobWritesEnabled);

  test('local garbage collection waits for an active push', () async {
    final folder = await scratch();
    final blobs = await FileBlobStore.open(folder);
    final local = await device('gc-during-sync', blobs: blobs);
    final orphan = await blobs.put(fixtureBytes(1));
    var now = DateTime.now();
    await File('${folder.path}/blobs/${BinaryRef.idOf(orphan)}')
        .setLastModified(now.subtract(const Duration(days: 8)));
    await local.store.createNote(document: noteDocumentFromLines(['Pending note']));
    await local.store.writeMeta(blobMigrationKey, 'done');
    final gc = BlobGc(local.store, blobs, now: () => now);
    await gc.run();
    now = now.add(const Duration(days: 7));

    final started = Completer<void>();
    final finish = Completer<void>();
    server.onPush = () {
      started.complete();
      return finish.future;
    };
    final sync = local.sync.syncNow();
    await started.future;
    final sweep = gc.run();
    try {
      await Future<void>.delayed(Duration.zero);
      expect(await blobs.has(orphan), isTrue);
    } finally {
      finish.complete();
      await Future.wait([sync, sweep]);
    }
    expect(await blobs.has(orphan), isFalse);
  });

  test('uploads only missing blobs before pushing and keeps unavailable records queued', () async {
    final blobs = await FileBlobStore.open(await scratch());
    final local = await device('upload-blobs', blobs: blobs);
    final upload = fixtureBytes(1);
    final localRef = await blobs.put(upload);
    final remote = fixtureBytes(2);
    final remoteId = await blobIdFor(remote);
    final absent = fixtureBytes(3);
    final absentId = await blobIdFor(absent);
    server.blobs[remoteId] = remote;
    final ready = await local.store.createNote(
      document: imageDocument([localRef, 'rnblob:$remoteId']),
    );
    final blocked = await local.store.createNote(document: imageDocument(['rnblob:$absentId']));
    final text = await local.store.createNote(
      document: noteDocumentFromLines(['rnblob:$absentId']),
    );

    await local.sync.syncNow();

    final localId = localRef.substring('rnblob:'.length);
    expect(server.blobCalls.where((call) => !call.startsWith('download ')), [
      startsWith('missing '),
      'upload $localId',
      'push',
    ]);
    expect(server.blobCalls.first.split(' ').skip(1).toSet(), {localId, remoteId, absentId});
    expect(server.blobs[localId], upload);
    expect(server.records.keys.toSet(), {'note/${ready.id}', 'note/${text.id}'});
    expect((await local.store.pendingChanges()).single.key.id, blocked.id);
    expect(local.sync.status.value.hasMissingBlobs, isTrue);

    await blobs.put(absent);
    await local.sync.syncNow();
    expect(server.records.keys, contains('note/${blocked.id}'));
    expect(await local.store.pendingChanges(), isEmpty);
    expect(local.sync.status.value.hasMissingBlobs, isFalse);
    await local.store
        .watchMeta<List>('sync.blobDownloads.https://sync.test')
        .firstWhere((queue) => queue == null);
  });

  test('upload failures block only the notes that use those blobs', () async {
    final blobs = await FileBlobStore.open(await scratch());
    final local = await device('upload-failure', blobs: blobs);
    final remote = await device('remote-during-upload-failure');
    final incoming = await remote.store.createNote(document: noteDocumentFromLines(['Remote']));
    await remote.sync.syncNow();

    final rejected = await blobs.put(fixtureBytes(1));
    final interrupted = await blobs.put(fixtureBytes(2));
    final valid = await blobs.put(fixtureBytes(3));
    final blocked = [
      await local.store.createNote(document: imageDocument([rejected])),
      await local.store.createNote(document: imageDocument([interrupted])),
      await local.store.createNote(document: imageDocument([rejected, valid])),
    ];
    final ready = await local.store.createNote(document: imageDocument([valid]));
    final text = await local.store.createNote(document: noteDocumentFromLines(['Text']));
    server.onUpload = (id) async {
      if (id == BinaryRef.idOf(rejected)) throw const SyncException('413 Blob exceeds 25 MB.');
      if (id == BinaryRef.idOf(interrupted)) throw StateError('Interrupted upload');
    };

    await local.sync.syncNow();

    expect(local.sync.status.value.phase, SyncPhase.idle);
    expect(local.sync.status.value.hasMissingBlobs, isTrue);
    expect((await local.store.note(incoming.id))?.title, 'Remote');
    expect(
      server.records.keys,
      unorderedEquals(['note/${incoming.id}', 'note/${ready.id}', 'note/${text.id}']),
    );
    expect(
      (await local.store.pendingChanges()).map((record) => record.key.id),
      unorderedEquals(blocked.map((note) => note.id)),
    );

    server.onUpload = null;
    await local.sync.syncNow();
    expect(await local.store.pendingChanges(), isEmpty);
    expect(local.sync.status.value.hasMissingBlobs, isFalse);
    expect(server.records.keys, containsAll(blocked.map((note) => 'note/${note.id}')));
  });

  test(
    'pull persists downloads before advancing the cursor and resumes with two workers',
    () async {
      final dir = await scratch();
      final dbPath = '${dir.path}/notes.db';
      final blobs = await FileBlobStore.open(dir);
      final author = await device('remote-author');
      final ids = <String>[];
      for (var i = 0; i < 3; i++) {
        final bytes = fixtureBytes(i);
        final id = await blobIdFor(bytes);
        server.blobs[id] = bytes;
        ids.add(id);
      }
      final note = await author.store.createNote(
        document: imageDocument(ids.map((id) => 'rnblob:$id')),
      );
      await author.sync.syncNow();
      const endpoint = 'https://sync.test';
      const queueKey = 'sync.blobDownloads.$endpoint';
      final firstAttempt = Completer<void>();
      final offline = Completer<Uint8List?>();
      server.onDownload = (_) {
        if (!firstAttempt.isCompleted) firstAttempt.complete();
        return offline.future;
      };
      final firstDb = await databaseFactoryIo.openDatabase(dbPath);
      final store = await NotesStore.open(firstDb, now: now);
      await store.writeMetaEntries({'sync.endpoint': endpoint, 'sync.token': 'secret'});
      final first = SyncEngine(store, blobs: Future.value(blobs), backendFactory: (_) => server);
      try {
        await first.syncNow();
        await firstAttempt.future;
        expect(await store.readMeta<String>('sync.cursor'), isNotEmpty);
        expect(await store.pendingBlobDownloads(endpoint), ids);
        expect(await store.note(note.id), isNotNull);
      } finally {
        first.dispose();
        offline.complete(null);
        await firstDb.close();
      }

      final secondDb = await databaseFactoryIo.openDatabase(dbPath);
      addTearDown(secondDb.close);
      final reopened = await NotesStore.open(secondDb, now: now);
      expect(await reopened.pendingBlobDownloads(endpoint), ids);
      final twoStarted = Completer<void>();
      final release = Completer<void>();
      final downloads = <String>[];
      server.onDownload = (id) async {
        downloads.add(id);
        if (downloads.length == 2) twoStarted.complete();
        await release.future;
        return server.blobs[id];
      };
      final second = SyncEngine(
        reopened,
        blobs: Future.value(blobs),
        backendFactory: (_) => server,
      );
      addTearDown(second.dispose);
      await second.syncNow();
      await twoStarted.future;
      // Two download workers start together, so either may request first.
      expect(downloads, unorderedEquals(ids.take(2)));
      final empty = reopened.watchMeta<List>(queueKey).firstWhere((queue) => queue == null);
      release.complete();
      await empty;
      expect(downloads, unorderedEquals(ids));
      expect((await blobs.list()).toSet(), ids.map((id) => 'rnblob:$id').toSet());
    },
  );

  test('background retries a blob whose bytes do not match its ID', () async {
    final author = await device('retry-author');
    final bytes = fixtureBytes(6);
    final damaged = fixtureBytes(7);
    final id = await blobIdFor(bytes);
    server.blobs[id] = bytes;
    await author.store.createNote(document: imageDocument(['rnblob:$id']));
    await author.sync.syncNow();
    final timeSinceFailure = Stopwatch();
    server.onDownload = (_) async {
      if (timeSinceFailure.isRunning) {
        expect(timeSinceFailure.elapsed, greaterThanOrEqualTo(const Duration(seconds: 1)));
        return bytes;
      }
      timeSinceFailure.start();
      return damaged;
    };
    final blobs = await FileBlobStore.open(await scratch());
    final local = await device('retry-device', blobs: blobs);
    final available = <String>[];
    final subscription = local.sync.availableBlobs.listen(available.add);
    addTearDown(subscription.cancel);
    final firstArrival = local.sync.availableBlobs.first;
    await local.sync.syncNow();
    expect(await firstArrival, id);
    await local.store
        .watchMeta<List>('sync.blobDownloads.https://sync.test')
        .firstWhere((queue) => queue == null);
    expect(await blobs.list(), ['rnblob:$id']);
    expect(await blobs.get('rnblob:$id'), bytes);
    expect(server.blobCalls.where((call) => call == 'download $id'), hasLength(2));
    expect(available, [id]);
  });

  test('on-demand readers share one download and use the stored copy afterward', () async {
    final blobs = await FileBlobStore.open(await scratch());
    final bytes = fixtureBytes(7);
    final id = await blobIdFor(bytes);
    final ref = 'rnblob:$id';
    final started = Completer<void>();
    final reply = Completer<Uint8List?>();
    server.onDownload = (_) {
      if (!started.isCompleted) started.complete();
      return reply.future;
    };
    final local = await device('on-demand', blobs: blobs);
    final resolver = BinaryResolver(store: Future.value(blobs), fetchBlob: local.sync.fetchBlob);
    final requests = [resolver.loadBinary(ref), resolver.loadBinary(ref)];
    await started.future;
    reply.complete(bytes);
    expect(await Future.wait(requests), [bytes, bytes]);
    expect(await resolver.loadBinary(ref), bytes);
    expect(await blobs.get(ref), bytes);
    expect(server.blobCalls, ['download $id']);
  });

  test('an unconfigured resolver returns a placeholder without contacting a backend', () async {
    final blanks = await FileBlobStore.open(await scratch());
    final local = await device('no-blob-sync', blobs: blanks);
    await local.store.writeMeta('sync.token', '');
    final resolver = BinaryResolver(store: Future.value(blanks), fetchBlob: local.sync.fetchBlob);
    expect(await resolver.loadBinary('rnblob:${await blobIdFor(fixtureBytes(0))}'), isNull);
    expect(server.blobCalls, isEmpty);
  });

  test('the later edit wins when both devices change a note', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final note = await phone.store.createNote(document: noteDocumentFromLines(['v1']));
    await phone.sync.syncNow();
    await laptop.sync.syncNow();

    clock = 2000;
    await laptop.store.updateDocument(note.id, noteDocumentFromLines(['laptop edit']));
    clock = 3000;
    await phone.store.updateDocument(note.id, noteDocumentFromLines(['phone edit']));

    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    await phone.sync.syncNow();

    expect((await phone.store.note(note.id))!.title, 'phone edit');
    expect((await laptop.store.note(note.id))!.title, 'phone edit');
    expect(await laptop.store.pendingChanges(), isEmpty);
  });

  test('two edits with the same time end up the same on both devices', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final note = await phone.store.createNote(document: noteDocumentFromLines(['Draft']));
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    clock += 100;
    await phone.store.updateDocument(note.id, noteDocumentFromLines(['Phone']));
    await laptop.store.updateDocument(note.id, noteDocumentFromLines(['Laptop']));
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    await phone.sync.syncNow();
    final copy = (await laptop.store.note(note.id))!;
    expect(copy.title, 'Laptop');
    expect((await phone.store.note(note.id))!.toJson(), copy.toJson());
  });

  test('pulls page through every remote change', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    for (var i = 0; i < 5; i++) {
      await phone.store.createNote(document: noteDocumentFromLines(['Note $i']));
    }
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    expect(await laptop.store.watchNotes().first, hasLength(5));
  });

  test('deletes and folders travel too', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final folder = await phone.store.createFolder('Recipes');
    final note = await phone.store.createNote(folderId: folder.id);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    expect((await laptop.store.folders()).map((f) => f.name), contains('Recipes'));

    clock = 5000;
    await phone.store.trashNote(note.id);
    await phone.store.purgeNote(note.id);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    expect((await laptop.store.note(note.id))!.purged, isTrue);
  });

  test('folder delete and recovery travel across pages and include offline additions', () async {
    server.pageSize = 1;
    final phone = await device('phone');
    final laptop = await device('laptop');
    final parent = await phone.store.createFolder('Work');
    final folder = await phone.store.createFolder('Drafts', parentId: parent.id);
    final note = await phone.store.createNote(folderId: folder.id);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    final offlineFolder = await laptop.store.createFolder('Offline', parentId: folder.id);
    final extra = await laptop.store.createNote(folderId: offlineFolder.id);
    clock = 2000;
    await phone.store.removeFolder(parent.id);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    expect((await laptop.store.folder(parent.id))!.inTrash, isTrue);
    expect((await laptop.store.folder(folder.id))!.parentId, parent.id);
    expect((await laptop.store.note(note.id))!.trashRootId, parent.id);
    expect((await laptop.store.note(extra.id))!.trashRootId, parent.id);
    clock = 3000;
    await phone.store.restoreFolder(parent.id);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    await phone.sync.syncNow();
    expect((await phone.store.folder(parent.id))!.visible, isTrue);
    expect((await phone.store.folder(folder.id))!.parentId, parent.id);
    expect((await phone.store.watchNotes(folderId: folder.id).first).map((n) => n.id), [note.id]);
    expect((await phone.store.folder(offlineFolder.id))!.parentId, folder.id);
    expect((await phone.store.watchNotes(folderId: offlineFolder.id).first).single.id, extra.id);
  });

  test('offline password setup leaves the losing envelopes available for recovery', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final local = _PausingLocker();
    final remote = NoteLocker(iterations: 1);
    addTearDown(local.dispose);
    addTearDown(remote.dispose);
    await remote.configurePassword(laptop.store, 'current');
    final secondNote = await laptop.store.createNote(document: noteDocumentFromLines(['Current']));
    expect(await remote.lockNote(laptop.store, secondNote), isNotNull);
    clock += 100;
    await local.configurePassword(phone.store, 'old');
    final firstNote = await phone.store.createNote(
      document: noteDocumentFromLines(['Rejected', 'secret']),
    );
    expect(await local.lockNote(phone.store, firstNote), isNotNull);
    await laptop.sync.syncNow();
    final extra = await phone.store.createNote();
    local.pauseNextSeal();
    final inFlight = local.lockNote(phone.store, extra);
    await local.sealing.future.timeout(const Duration(seconds: 3));

    final invalidated = Completer<void>();
    local.addListener(() {
      if (!local.isUnlocked && !invalidated.isCompleted) invalidated.complete();
    });
    await phone.sync.syncNow();
    await invalidated.future.timeout(const Duration(seconds: 3));
    local.resume.complete();
    expect(await inFlight, isNull);
    expect((await phone.store.note(extra.id))!.locked, isFalse);
    expect(await phone.store.note(firstNote.id), isNull);
    expect(await phone.store.pendingChanges(), isEmpty);
    expect(await phone.store.hasLockRecoveries(), isTrue);
    final recovery = (await phone.store.lockRecoveries()).single;
    expect(recovery.note.id, firstNote.id);
    expect(recovery.note.plainText, firstNote.title);
    expect(await local.validatePassword(phone.store, password: 'old'), isFalse);
    expect(await local.changePassword(phone.store, 'current', 'next'), PasswordChange.changed);
    expect(await local.recoverLockedNote(phone.store, recovery, 'wrong'), isFalse);
    expect(await local.recoverLockedNote(phone.store, recovery, 'old'), isTrue);
    expect(await phone.store.lockRecoveries(), isEmpty);
    final copy = (await phone.store.lockedNotes()).singleWhere((note) => note.title == 'Rejected');
    expect(copy.id, isNot(firstNote.id));
    expect(await local.open(copy.lock!, (await local.keyFor(copy.lock!))!), firstNote.document);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    expect((await laptop.store.note(copy.id))!.lock, copy.lock);
    expect(await laptop.store.note(firstNote.id), isNull);
  });

  test('rotation aborts when sync edits a snapshot and retries above the remote version', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final local = _PausingLocker();
    final remote = NoteLocker(iterations: 1);
    addTearDown(local.dispose);
    addTearDown(remote.dispose);
    final first = await laptop.store.createNote(document: noteDocumentFromLines(['First']));
    final second = await laptop.store.createNote(document: noteDocumentFromLines(['Second']));
    await remote.configurePassword(laptop.store, 'old');
    final one = (await remote.lockNote(laptop.store, first))!;
    await remote.lockNote(laptop.store, second);
    await laptop.sync.syncNow();
    await phone.sync.syncNow();
    final before = await phone.store.lockSnapshot();

    local.pauseNextSeal();
    final rotation = local.changePassword(phone.store, 'old', 'next');
    await local.sealing.future.timeout(const Duration(seconds: 3));
    final oldClock = clock;
    clock += 10000;
    final edited = noteDocumentFromLines(['Remote edit', 'Keep this']);
    final changed = (await laptop.store.saveLocked(
      one.note.id,
      await remote.seal(edited, one.key),
      'Remote edit',
      expectedLock: one.note.lock,
    ))!;
    await laptop.sync.syncNow();
    clock = oldClock;
    await phone.sync.syncNow();
    local.resume.complete();

    expect(await rotation, PasswordChange.conflict);
    expect(samePasswordState((await phone.store.lockSnapshot()).password, before.password), isTrue);
    expect((await phone.store.note(first.id))?.toJson(), changed.toJson());
    expect(
      (await phone.store.note(second.id))?.lock,
      before.notes.firstWhere((n) => n.id == second.id).lock,
    );

    expect(await local.changePassword(phone.store, 'old', 'next'), PasswordChange.changed);
    final rotated = (await phone.store.note(first.id))!;
    expect(rotated.updatedAt, changed.updatedAt + 1);
    expect(rotated.editedAt, changed.editedAt);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    final copy = (await laptop.store.note(first.id))!;
    expect(copy.toJson(), rotated.toJson());
    final key = (await remote.unlock(copy.lock!, 'next'))!;
    expect(await remote.open(copy.lock!, key), edited);
  });

  group('a locked note', () {
    late Device phone;
    late NoteLocker locker;
    late ({Note note, NoteKey key}) locked;

    Future<Note> current() async => (await phone.store.note(locked.note.id))!;

    /// The server has the edit, and the phone does not know it.
    Future<void> editAndLoseReply() async {
      clock += 100;
      final edited = noteDocumentFromLines(['Note', 'Edited']);
      expect(await locker.saveEditedNote(phone.store, locked.note, edited, locked.key), isNotNull);
      server.loseReply = true;
      await phone.sync.syncNow();
      expect(phone.sync.status.value.phase, SyncPhase.failed);
      clock += 100;
    }

    setUp(() async {
      server = RotatingServer();
      phone = await device('phone');
      locker = NoteLocker(iterations: 1);
      addTearDown(locker.dispose);
      await locker.configurePassword(phone.store, 'old');
      final note = await phone.store.createNote(document: noteDocumentFromLines(['Note', 'Text']));
      locked = (await locker.lockNote(phone.store, note))!;
      await phone.sync.syncNow();
    });

    test('stays deleted when the reply to its last edit was lost', () async {
      await editAndLoseReply();
      await phone.store.purgeNote(locked.note.id);
      await phone.sync.syncNow();
      expect((await current()).purged, isTrue);
      expect(server.records['note/${locked.note.id}']!.record.data['purged'], isTrue);
    });

    test('stays unlocked when the reply to its last edit was lost', () async {
      await editAndLoseReply();
      final clear = noteDocumentFromLines(['Note', 'Unlocked']);
      await phone.store.removeLock(locked.note.id, clear, expected: await current());
      await phone.sync.syncNow();
      expect((await current()).document, clear);
      expect(server.records['note/${locked.note.id}']!.record.data['document'], clear);
      expect(await phone.store.hasLocalSyncCopies(), isFalse);
    });

    test('takes two new passwords when the reply to the first was lost', () async {
      expect(await locker.changePassword(phone.store, 'old', 'second'), PasswordChange.changed);
      server.loseReply = true;
      await phone.sync.syncNow();
      expect(phone.sync.status.value.phase, SyncPhase.failed);
      expect(await locker.changePassword(phone.store, 'second', 'third'), PasswordChange.changed);
      await phone.sync.syncNow();
      expect(phone.sync.status.value.error, isNull);
      expect(await phone.store.hasLockRecoveries(), isFalse);
      final stored = server.records['note/${locked.note.id}']!.record.data['lock'] as Map;
      expect(stored['mac'], (await current()).lock!['mac']);
      expect(await locker.unlock((await current()).lock!, 'third'), isNotNull);
    });

    test('keeps a new password after it is unlocked and locked again', () async {
      await locker.changePassword(phone.store, 'old', 'next');
      final clear = noteDocumentFromLines(['Note', 'Again']);
      final unlocked = await phone.store.removeLock(
        locked.note.id,
        clear,
        expected: await current(),
      );
      await locker.lockNote(phone.store, unlocked!);
      await phone.sync.syncNow();
      expect(phone.sync.status.value.error, isNull);
      expect(await phone.store.hasLockRecoveries(), isFalse);
      expect(await locker.unlock((await current()).lock!, 'next'), isNotNull);
    });

    test('stays deleted when the user deletes it while an edit uploads', () async {
      clock += 100;
      final edited = noteDocumentFromLines(['Note', 'Edited']);
      await locker.saveEditedNote(phone.store, locked.note, edited, locked.key);
      server.onPush = () async {
        server.onPush = null;
        clock += 100;
        await phone.store.purgeNote(locked.note.id);
      };
      await phone.sync.syncNow();
      await phone.sync.syncNow();
      expect((await current()).purged, isTrue);
      expect(server.records['note/${locked.note.id}']!.record.data['purged'], isTrue);
    });

    test('keeps unlocked text in a copy when a newer locked version replaces it', () async {
      final laptop = await device('laptop');
      await laptop.sync.syncNow();
      await editAndLoseReply();
      server.records.remove('note/${locked.note.id}');
      final clear = noteDocumentFromLines(['Note', 'Typed after the unlock']);
      await phone.store.removeLock(locked.note.id, clear, expected: await current());
      clock += 100;
      await laptop.store.setPinned(locked.note.id, true);
      await laptop.sync.syncNow();
      await phone.sync.syncNow();
      expect((await current()).lock!['mac'], locked.note.lock!['mac']);
      final copy = (await phone.store.allNotes()).singleWhere((note) => note.id != locked.note.id);
      expect(copy.document, clear);
    });

    test('keeps text that another device typed on the server it moves to', () async {
      final laptop = await device('laptop');
      final first = server;
      final other = RotatingServer()..records.addAll(server.records);
      server = other;
      await laptop.sync.syncNow();
      clock += 100;
      final typed = noteDocumentFromLines(['Note', 'Typed on the other server']);
      final seen = await laptop.store.note(locked.note.id);
      await laptop.store.removeLock(locked.note.id, typed, expected: seen);
      await laptop.sync.syncNow();
      server = first;
      clock += 100;
      await locker.changePassword(phone.store, 'old', 'next');
      await phone.sync.syncNow();
      server = other;
      await phone.sync.saveSettings(
        const SyncSettings(endpoint: 'https://other.test', token: 'secret'),
      );
      expect(phone.sync.status.value.error, isNull);
      expect(
        (await phone.store.allNotes()).map((note) => note.plainText),
        contains(contains('Typed on the other server')),
      );
    });

    test('takes a new password to a server that has the old one', () async {
      final other = RotatingServer()..records.addAll(server.records);
      await locker.changePassword(phone.store, 'old', 'next');
      await phone.sync.syncNow();
      // The earlier app version did not keep these.
      await phone.forgetLockVersions();
      server = other;
      await phone.sync.saveSettings(
        const SyncSettings(endpoint: 'https://other.test', token: 'secret'),
      );
      expect(phone.sync.status.value.error, isNull);
      expect(await phone.store.hasLockRecoveries(), isFalse);
      final stored = other.records['note/${locked.note.id}']!.record.data['lock'] as Map;
      expect(await locker.unlock(stored.cast(), 'next'), isNotNull);
    });

    test('stays deleted when its device moves to a server that has it', () async {
      final other = RotatingServer()..records.addAll(server.records);
      await phone.store.purgeNote(locked.note.id);
      await phone.sync.syncNow();
      server = other;
      await phone.sync.saveSettings(
        const SyncSettings(endpoint: 'https://other.test', token: 'secret'),
      );
      expect((await current()).purged, isTrue);
      expect(other.records['note/${locked.note.id}']!.record.data['purged'], isTrue);
    });
  });

  test('a password changed before its first sync takes a newer edit and goes on', () async {
    server = RotatingServer();
    final phone = await device('phone');
    final laptop = await device('laptop');
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    final note = await phone.store.createNote(document: noteDocumentFromLines(['Note']));
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    await locker.configurePassword(phone.store, 'first');
    await locker.lockNote(phone.store, note);
    await locker.changePassword(phone.store, 'first', 'second');
    clock += 100;
    await laptop.store.updateDocument(note.id, noteDocumentFromLines(['Newer']));
    await laptop.sync.syncNow();
    await phone.sync.syncNow();
    expect(phone.sync.status.value.error, isNull);
    expect(await phone.store.pendingChanges(), isEmpty);
    expect((await phone.store.note(note.id))!.title, 'Newer');
    expect(server.records, contains('$notePasswordSyncKey'));
  });

  test('retention pulls a remote recovery before expiry, including after startup', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    await phone.sync.start();
    final folder = await phone.store.createFolder('Saved');
    await phone.store.removeFolder(folder.id);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    await laptop.store.restoreFolder(folder.id);
    await laptop.sync.syncNow();
    clock += trashRetention.inMilliseconds;
    await phone.sync.syncNow();
    expect((await phone.store.folder(folder.id))!.visible, isTrue);
    await phone.store.removeFolder(folder.id);
    clock += trashRetention.inMilliseconds;
    await phone.sync.syncNow();
    expect((await phone.store.folder(folder.id))!.removed, isTrue);
  });

  test('expiry loses to an edit that this device has not seen', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final note = await phone.store.createNote(document: noteDocumentFromLines(['Draft']));
    final folder = await phone.store.createFolder('Saved');
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    clock += 1000;
    await phone.store.trashNote(note.id);
    await phone.store.removeFolder(folder.id);
    await phone.sync.syncNow();
    clock += 1000;
    await laptop.store.updateDocument(note.id, noteDocumentFromLines(['Edited offline']));
    await laptop.store.renameFolder(folder.id, 'Renamed offline');

    clock += trashRetention.inMilliseconds;
    await phone.sync.syncNow();
    expect((await phone.store.note(note.id))!.purged, isTrue);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    await phone.sync.syncNow();
    for (final store in [phone.store, laptop.store]) {
      expect((await store.note(note.id))!.title, 'Edited offline');
      expect((await store.folder(folder.id))!.name, 'Renamed offline');
    }
  });

  test('periodic expiry continues without a sync backend', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('local-only');
    final store = await NotesStore.open(db, now: now);
    var checked = Completer<void>();
    final sync = SyncEngine(
      store,
      interval: const Duration(milliseconds: 10),
      backendFactory: (_) => fail('Local store contacted network'),
      purgeExpiredTrash: () async {
        await store.purgeExpiredTrash();
        if (!checked.isCompleted) checked.complete();
      },
    );
    addTearDown(() async {
      sync.dispose();
      await sync.syncNow();
      await db.close();
    });
    await sync.start();
    final note = await store.createNote();
    await store.trashNote(note.id);
    clock += trashRetention.inMilliseconds - 1;
    checked = Completer<void>();
    await checked.future.timeout(const Duration(seconds: 3));
    expect((await store.note(note.id))!.purged, isFalse);

    clock++;
    final expired = await store
        .watchNote(note.id)
        .firstWhere((n) => n?.purged == true)
        .timeout(const Duration(seconds: 3));
    expect(expired!.purged, isTrue);
    expect(sync.status.value.phase, SyncPhase.off);
  });

  test('switching servers sends every record to the new one', () async {
    final phone = await device('phone');
    await phone.store.createNote(document: noteDocumentFromLines(['Kept']));
    await phone.sync.syncNow();
    final first = server;
    server = FakeServer();
    await phone.sync.saveSettings(
      const SyncSettings(endpoint: 'https://other.test', token: 'secret'),
    );
    expect(server.records.keys, containsAll(first.records.keys));
  });

  test('a sync that is running in another tab does not empty the queue for a new server', () async {
    final phone = await device('phone');
    await phone.store.createNote(document: noteDocumentFromLines(['Kept']));
    final first = server;
    final second = FakeServer();
    final otherTab = SyncEngine(phone.store, backendFactory: (_) => first);
    addTearDown(otherTab.dispose);
    late Future<void> switching;
    first.onPush = () async {
      first.onPush = null;
      server = second;
      switching = phone.sync.saveSettings(
        const SyncSettings(endpoint: 'https://other.test', token: 'secret'),
      );
      await pumpEventQueue();
    };
    await otherTab.syncNow();
    await switching;
    expect(second.records.keys, containsAll(first.records.keys));
    expect(await phone.store.pendingChanges(), isEmpty);
  });

  test('an unexpected error marks sync failed instead of escaping', () async {
    final phone = await device('phone');
    final broken = SyncEngine(
      phone.store,
      backendFactory: (_) => throw const FormatException('bad url'),
    );
    await broken.syncNow();
    expect(broken.status.value.phase, SyncPhase.failed);
  });

  test('without settings sync stays off and keeps changes pending', () async {
    final store = await NotesStore.open(
      await newDatabaseFactoryMemory().openDatabase('offline'),
      now: now,
    );
    final sync = SyncEngine(store, backendFactory: (_) => server);
    await store.createNote();
    await sync.syncNow();
    expect(sync.status.value.phase, SyncPhase.off);
    expect(await store.pendingChanges(), isNotEmpty);
  });

  test('a rejected token reports a failure and keeps changes pending', () async {
    final phone = await device('phone');
    final failing = SyncEngine(phone.store, backendFactory: (_) => _RejectingBackend());
    await phone.store.createNote();
    await failing.syncNow();
    expect(failing.status.value.phase, SyncPhase.failed);
    expect(await phone.store.pendingChanges(), isNotEmpty);
  });
}

Uint8List fixtureBytes(int marker) => Uint8List.fromList([marker, 0, 255]);

Map<String, Object?> imageDocument(Iterable<String> refs) => {
  'document': {
    'type': 'page',
    'children': [
      for (final ref in refs)
        {
          'type': 'image',
          'data': {'url': ref},
        },
    ],
  },
};

class _RejectingBackend implements SyncBackend {
  @override
  Future<Set<String>> missing(Set<String> ids) async => fail('unexpected missing check');

  @override
  Future<void> upload(String id, Uint8List bytes) async => fail('unexpected upload');

  @override
  Future<Uint8List?> download(String id) async => fail('unexpected download');

  @override
  Future<String?> writeNotice() async => null;

  @override
  Future<PullPage> pull(String cursor, {required bool rewind}) =>
      throw const SyncException('rejected', unauthorized: true);

  @override
  Future<PushResult> push(List<SyncRecord> records) =>
      throw const SyncException('rejected', unauthorized: true);
}

class _PausingLocker extends NoteLocker {
  _PausingLocker() : super(iterations: 1);

  final sealing = Completer<void>();
  final resume = Completer<void>();
  bool _pause = false;

  void pauseNextSeal() => _pause = true;

  @override
  Future<Map<String, Object?>> seal(Map<String, Object?> document, NoteKey key) async {
    if (_pause) {
      _pause = false;
      sealing.complete();
      await resume.future;
    }
    return super.seal(document, key);
  }
}
