// Runs the Dart sync client against a live Worker. Start one with
// `npm run dev` in worker/ (local R2), then:
// RAYNOTES_SYNC_URL=http://127.0.0.1:8787 RAYNOTES_SYNC_TOKEN=... flutter test test/integration
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:uuid/uuid.dart';

final _url = Platform.environment['RAYNOTES_SYNC_URL'];
final _token = Platform.environment['RAYNOTES_SYNC_TOKEN'] ?? '';

void main() {
  Future<(NotesStore, SyncEngine)> device(String name) async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase(name));
    final sync = SyncEngine(store);
    await sync.saveSettings(SyncSettings(endpoint: _url!, token: _token));
    return (store, sync);
  }

  test('two devices sync through the Worker', () async {
    final run = const Uuid().v4().substring(0, 8);
    final (phone, phoneSync) = await device('phone-$run');
    final (laptop, laptopSync) = await device('laptop-$run');

    final note = await phone.createNote(document: noteDocumentFromLines(['Hello $run']));
    await phoneSync.syncNow();
    expect(phoneSync.status.value.phase, SyncPhase.idle, reason: phoneSync.status.value.error);

    await laptopSync.syncNow();
    expect((await laptop.note(note.id))?.title, 'Hello $run');

    await laptop.updateDocument(note.id, noteDocumentFromLines(['Edited on laptop']));
    await laptopSync.syncNow();
    await phoneSync.syncNow();
    expect((await phone.note(note.id))?.title, 'Edited on laptop');
    expect(await phone.pendingChanges(), isEmpty);
  }, skip: _url == null ? 'Set RAYNOTES_SYNC_URL to run against a Worker' : false);

  test('a wrong token is reported', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('bad'));
    final sync = SyncEngine(store);
    await sync.saveSettings(SyncSettings(endpoint: _url!, token: 'wrong-token'));
    expect(sync.status.value.phase, SyncPhase.failed);
  }, skip: _url == null ? 'Set RAYNOTES_SYNC_URL to run against a Worker' : false);
}
