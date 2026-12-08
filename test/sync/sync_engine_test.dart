import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/data/sync_record.dart';
import 'package:raynotes/sync/sync_backend.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:sembast/sembast_memory.dart';

/// An in-memory server with the same rules as the Worker: the newer
/// `updatedAt` wins, and every stored write gets a rising revision.
class FakeServer implements SyncBackend {
  final records = <String, ({SyncRecord record, int rev})>{};
  int _rev = 0;
  int pageSize = 2;

  @override
  Future<PushResult> push(List<SyncRecord> incoming) async {
    final accepted = <({SyncKey key, int updatedAt})>[];
    final newer = <SyncRecord>[];
    final rejectedLocks = <SyncKey>{};
    for (final record in incoming) {
      final existing = records[record.key.toString()];
      final check = records[notePasswordSyncKey.toString()]?.record;
      final revision = (check?.data['check'] as Map?)?['salt'];
      final lock = record.data['lock'] as Map?;
      final nextRevision = (record.data['check'] as Map?)?['salt'];
      if ((record.key == notePasswordSyncKey &&
              revision != null &&
              nextRevision != revision &&
              record.data['previousRevision'] != revision) ||
          (lock?[lockRevisionKey] != null && lock?[lockRevisionKey] != revision)) {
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
    return PushResult(accepted: accepted, newer: newer, rejectedLocks: rejectedLocks);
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
