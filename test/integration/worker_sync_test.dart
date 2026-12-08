// Runs the Dart sync client against a live Worker. Start one with
// `npm run dev` in worker/ (local R2), then:
// RAYNOTES_SYNC_URL=http://127.0.0.1:8787 RAYNOTES_SYNC_TOKEN=... flutter test test/integration
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:uuid/uuid.dart';

final _url = Platform.environment['RAYNOTES_SYNC_URL'];
final _token = Platform.environment['RAYNOTES_SYNC_TOKEN'] ?? '';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // This suite sends real HTTP requests to the test Worker.
  HttpOverrides.global = null;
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

  test(
    'concurrent offline passwords and stale edits stay recoverable through the Worker',
    () async {
      final run = const Uuid().v4();
      final (phone, phoneSync) = await device('phone-lock-$run');
      final (laptop, laptopSync) = await device('laptop-lock-$run');
      final author = NoteLocker(iterations: 1);
      final other = NoteLocker(iterations: 1);
      addTearDown(author.dispose);
      addTearDown(other.dispose);
      expect(await author.configurePassword(phone, 'phone password'), isTrue);
      expect(await other.configurePassword(laptop, 'laptop password'), isTrue);
      final first = await phone.createNote(
        document: noteDocumentFromLines(['Phone', 'Phone body']),
      );
      final second = await laptop.createNote(
        document: noteDocumentFromLines(['Laptop', 'Laptop body']),
      );
      await author.lockNote(phone, first);
      await other.lockNote(laptop, second);

      await Future.wait([phoneSync.syncNow(), laptopSync.syncNow()]);
      await Future.wait([phoneSync.syncNow(), laptopSync.syncNow()]);
      expect(phoneSync.status.value.phase, SyncPhase.idle, reason: phoneSync.status.value.error);
      expect(laptopSync.status.value.phase, SyncPhase.idle, reason: laptopSync.status.value.error);
      final phoneLost = (await phone.lockRecoveries()).isNotEmpty;
      final (
        winner,
        winnerSync,
        activeLocker,
        winningPassword,
        original,
        loser,
        loserSync,
        losingLocker,
        losingPassword,
      ) = phoneLost
          ? (
              laptop,
              laptopSync,
              other,
              'laptop password',
              second,
              phone,
              phoneSync,
              author,
              'phone password',
            )
          : (
              phone,
              phoneSync,
              author,
              'phone password',
              first,
              laptop,
              laptopSync,
              other,
              'laptop password',
            );
      expect(await winner.lockRecoveries(), isEmpty);
      final recovered = (await loser.lockRecoveries()).single;
      expect((await winner.lockedNotes()).single.id, original.id);
      expect((await loser.lockedNotes()).single.id, original.id);
      expect(await winner.note(recovered.note.id), isNull);
      expect(await losingLocker.validatePassword(loser, password: winningPassword), isTrue);
      expect(await losingLocker.recoverLockedNote(loser, recovered, losingPassword), isTrue);
      await loserSync.syncNow();
      await winnerSync.syncNow();
      expect(await winner.lockedNotes(), hasLength(2));

      // Offline removals must reach the server under the old password.
      final unlockOffline = await winner.createNote(document: noteDocumentFromLines(['Unlock']));
      final purgeOffline = await winner.createNote(document: noteDocumentFromLines(['Purge']));
      await activeLocker.lockNote(winner, unlockOffline);
      await activeLocker.lockNote(winner, purgeOffline);
      await winner.trashNote(purgeOffline.id);
      await winnerSync.syncNow();
      await loserSync.syncNow();
      expect((await loser.note(unlockOffline.id))!.locked, isTrue);
      expect((await loser.note(purgeOffline.id))!.locked, isTrue);
      await winner.removeLock(unlockOffline.id, unlockOffline.document);
      await winner.purgeNote(purgeOffline.id);

      final stale = (await loser.note(original.id))!;
      final staleKey = (await losingLocker.keyFor(stale.lock!))!;
      expect(
        await activeLocker.changePassword(winner, winningPassword, 'rotated'),
        PasswordChange.changed,
      );
      await winnerSync.syncNow();
      final rotated = (await winner.note(original.id))!;
      expect(winnerSync.status.value.phase, SyncPhase.idle, reason: winnerSync.status.value.error);
      final (observer, observerSync) = await device('rotated-reader-$run');
      addTearDown(observerSync.dispose);
      final rotatedReader = NoteLocker(iterations: 1);
      addTearDown(rotatedReader.dispose);
      expect(await rotatedReader.validatePassword(observer, password: 'rotated'), isTrue);
      final revision = passwordRevision(await observer.notePasswordState());
      expect((await observer.note(unlockOffline.id))!.locked, isFalse);
      expect((await observer.note(purgeOffline.id))!.purged, isTrue);
      final rotatedNotes = await observer.lockedNotes();
      expect(rotatedNotes, hasLength(2));
      for (final note in rotatedNotes) {
        expect(note.lock![lockRevisionKey], revision);
        expect(await rotatedReader.keyFor(note.lock!), isNotNull);
      }
      final lateDraft = noteDocumentFromLines([original.title, 'Unsynced offline text']);
      final edited = await loser.saveLocked(
        stale.id,
        await losingLocker.seal(lateDraft, staleKey),
        original.title,
        expected: stale,
      );
      expect(edited, isNotNull);
      await loserSync.syncNow();
      expect((await loser.note(original.id))!.lock, rotated.lock);
      expect((await winner.note(original.id))!.lock, rotated.lock);
      final staleRecovery = (await loser.lockRecoveries()).single;
      expect(staleRecovery.note.lock, edited!.lock);
      expect(await losingLocker.open(staleRecovery.note.lock!, staleKey), lateDraft);

      final clear = await winner.createNote(document: noteDocumentFromLines(['Clear first']));
      await winnerSync.syncNow();
      await loserSync.syncNow();
      final nowLocked = (await activeLocker.lockNote(winner, clear))!.note;
      await winnerSync.syncNow();
      final stalePlaintext = noteDocumentFromLines(['Clear first', 'Unseen lock draft']);
      await loser.updateDocument(clear.id, stalePlaintext);
      await loserSync.syncNow();
      await winnerSync.syncNow();
      expect((await loser.note(clear.id))!.lock, nowLocked.lock);
      expect((await winner.note(clear.id))!.lock, nowLocked.lock);
      expect(
        (await loser.allNotes()).any((note) => note.plainText.contains('Unseen lock draft')),
        isTrue,
      );
      expect(
        (await winner.allNotes()).any((note) => note.plainText.contains('Unseen lock draft')),
        isFalse,
      );
      expect(
        await activeLocker.changePassword(winner, 'rotated', 'attempted'),
        PasswordChange.changed,
      );
      expect(await losingLocker.validatePassword(loser, password: 'rotated'), isTrue);
      final before = (await loser.note(original.id))!;
      final changedDocument = noteDocumentFromLines(['Concurrent edit', 'Keep this remote text']);
      final currentKey = (await losingLocker.keyFor(before.lock!))!;
      final changed = (await losingLocker.saveEditedNote(
        loser,
        before,
        changedDocument,
        currentKey,
      ))!;
      await loserSync.syncNow();
      await winnerSync.syncNow();
      expect(winnerSync.status.value.phase, SyncPhase.failed);
      expect(winnerSync.status.value.error, contains('server password is active'));
      expect(await activeLocker.validatePassword(winner, password: 'rotated'), isTrue);
      expect((await winner.note(original.id))!.lock, changed.note.lock);
      final rejected = (await winner.lockRecoveries()).singleWhere(
        (item) => item.note.id == original.id,
      );
      expect(await activeLocker.recoverLockedNote(winner, rejected, 'attempted'), isTrue);
    },
    skip: _url == null ? 'Set RAYNOTES_SYNC_URL to run against a fresh Worker' : false,
  );

  test('a wrong token is reported', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('bad'));
    final sync = SyncEngine(store);
    await sync.saveSettings(SyncSettings(endpoint: _url!, token: 'wrong-token'));
    expect(sync.status.value.phase, SyncPhase.failed);
  }, skip: _url == null ? 'Set RAYNOTES_SYNC_URL to run against a Worker' : false);

  test('folder appearance, moves and subtree deletion sync through the Worker', () async {
    final run = const Uuid().v4().substring(0, 8);
    final (phone, phoneSync) = await device('folder-phone-$run');
    final (laptop, laptopSync) = await device('folder-laptop-$run');
    final parent = await phone.createFolder(
      'Work $run',
      appearance: const FolderAppearance(
        icon: 'briefcase',
        color: FolderColor.indigo,
        background: true,
      ),
    );
    final child = await phone.createFolder(
      'Drafts $run',
      parentId: parent.id,
      appearance: const FolderAppearance(emoji: '🌱', color: FolderColor.cyan),
    );
    final note = await phone.createNote(folderId: child.id);

    await phoneSync.syncNow();
    await laptopSync.syncNow();
    expect((await laptop.folder(parent.id))?.toJson(), parent.toJson());
    expect((await laptop.folder(child.id))?.toJson(), child.toJson());
    expect((await laptop.note(note.id))?.folderId, child.id);

    expect(await laptop.moveFolder(child.id, null), isTrue);
    await laptop.updateFolder(child.id, name: child.name, appearance: const FolderAppearance());
    await laptopSync.syncNow();
    await phoneSync.syncNow();
    final moved = (await phone.folder(child.id))!;
    expect(moved.parentId, isNull);
    expect(moved.appearance.emoji, isNull);
    expect(moved.appearance.color, isNull);

    await phone.moveFolder(child.id, parent.id);
    await phone.removeFolder(parent.id);
    await phoneSync.syncNow();
    await laptopSync.syncNow();
    expect((await laptop.folder(parent.id))?.inTrash, isTrue);
    expect((await laptop.folder(child.id))?.inTrash, isTrue);
    expect((await laptop.note(note.id))?.inTrash, isTrue);
    await laptop.restoreFolder(parent.id);
    await laptopSync.syncNow();
    await phoneSync.syncNow();
    expect((await phone.folder(child.id))?.parentId, parent.id);
    expect((await phone.watchNotes(folderId: child.id).first).single.id, note.id);
  }, skip: _url == null ? 'Set RAYNOTES_SYNC_URL to run against a Worker' : false);
}
