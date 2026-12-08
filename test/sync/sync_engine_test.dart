import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/data/sync_record.dart';
import 'package:raynotes/sync/sync_backend.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/sync/worker_backend.dart';
import 'package:sembast/sembast_memory.dart';

/// An in-memory server with the same rules as the Worker: the newer
/// `updatedAt` wins, and every stored write gets a rising revision.
class FakeServer implements SyncBackend {
  final records = <String, ({SyncRecord record, int rev})>{};
  int _rev = 0;
  int pageSize = 2;

  @override
  Future<String?> writeNotice() async => null;

  @override
  Future<PushResult> push(List<SyncRecord> incoming) async {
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
      records[record.key.toString()] = (record: record, rev: ++_rev);
      accepted.add((key: record.key, updatedAt: record.updatedAt));
    }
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

class Device {
  Device(this.store, this.sync);

  final NotesStore store;
  final SyncEngine sync;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeServer server;
  var clock = 1000;
  int now() => clock;

  Future<Device> device(String name) async {
    final db = await newDatabaseFactoryMemory().openDatabase(name);
    final store = await NotesStore.open(db, now: now);
    final sync = SyncEngine(store, backendFactory: (_) => server);
    addTearDown(() async {
      sync.dispose();
      await db.close();
    });
    await store.writeMeta('sync.endpoint', 'https://sync.test');
    await store.writeMeta('sync.token', 'secret');
    return Device(store, sync);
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

  test('old Worker stays read-only and keeps newer local edits pending', () async {
    final local = await device('local');
    final draft = await local.store.createNote(document: noteDocumentFromLines(['Local draft']));
    final remote = await local.store.createNote(document: noteDocumentFromLines(['Remote note']));
    await local.sync.syncNow();
    await local.store.updateDocument(draft.id, noteDocumentFromLines(['Offline edit']));
    final pending = (await local.store.pendingChanges()).single;
    final calls = <String>[];
    final backend = WorkerSyncBackend(
      endpoint: Uri.parse('https://old.test'),
      token: 'secret',
      client: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.url.path == '/v1/health') return http.Response('{"ok":true}', 200);
        return http.Response(
          jsonEncode({
            'cursor': 'upgrade-test',
            'hasMore': false,
            'records': [
              {...pending.toJson(), 'updatedAt': pending.updatedAt + 100},
              {
                'key': 'note/remote',
                'updatedAt': remote.updatedAt,
                'data': {...remote.toJson(), 'id': 'remote'},
              },
            ],
          }),
          200,
        );
      }),
    );
    final sync = SyncEngine(local.store, backendFactory: (_) => backend);
    addTearDown(sync.dispose);
    await sync.syncNow();
    expect(calls, ['GET /v1/health', 'GET /v1/pull']);
    expect(sync.status.value.phase, SyncPhase.readOnly);
    expect(sync.status.value.notice, contains('Update'));
    expect((await local.store.pendingChanges()).single.toJson(), pending.toJson());
    expect((await local.store.note('remote'))!.title, 'Remote note');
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
        if (request.method == 'GET') return http.Response('{"protocolVersion":3}', 200);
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
        if (request.url.path == '/v1/health') return http.Response('{"protocolVersion":3}', 200);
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

class _RejectingBackend implements SyncBackend {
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
