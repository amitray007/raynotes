import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/note_content.dart';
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
    for (final record in incoming) {
      final existing = records[record.key.toString()];
      if (existing != null && existing.record.updatedAt > record.updatedAt) {
        newer.add(existing.record);
        continue;
      }
      records[record.key.toString()] = (record: record, rev: ++_rev);
      accepted.add((key: record.key, updatedAt: record.updatedAt));
    }
    return PushResult(accepted: accepted, newer: newer);
  }

  @override
  Future<PullPage> pull(String cursor, {required bool rewind}) async {
    final since = int.tryParse(cursor) ?? 0;
    final after = records.values.where((e) => e.rev > since).toList()
      ..sort((a, b) => a.rev.compareTo(b.rev));
    final page = after.take(pageSize).toList();
    return PullPage(
      records: page.map((e) => e.record).toList(),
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
  late FakeServer server;
  var clock = 1000;
  int now() => clock;

  Future<Device> device(String name) async {
    final store = await NotesStore.open(
      await newDatabaseFactoryMemory().openDatabase(name),
      now: now,
    );
    final sync = SyncEngine(store, backendFactory: (_) => server);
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

  test('retention runs once on startup, after pulling a remote recovery', () async {
    final phone = await device('phone');
    final laptop = await device('laptop');
    final folder = await phone.store.createFolder('Saved');
    await phone.store.removeFolder(folder.id);
    await phone.sync.syncNow();
    await laptop.sync.syncNow();
    await laptop.store.restoreFolder(folder.id);
    await laptop.sync.syncNow();
    clock += trashRetention.inMilliseconds;
    await phone.sync.start();
    addTearDown(phone.sync.dispose);
    expect((await phone.store.folder(folder.id))!.visible, isTrue);
    await phone.store.removeFolder(folder.id);
    clock += trashRetention.inMilliseconds;
    await phone.sync.syncNow();
    expect((await phone.store.folder(folder.id))!.inTrash, isTrue);
    final restarted = SyncEngine(phone.store, backendFactory: (_) => server);
    addTearDown(restarted.dispose);
    await restarted.start();
    expect((await phone.store.folder(folder.id))!.removed, isTrue);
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
