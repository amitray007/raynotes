import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/document_binaries.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

import '../support/test_blobs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Few rounds keep the test fast; the app uses many more.
  NoteLocker locker() => NoteLocker(iterations: 1000);

  test('a sealed note opens with the password and hides its text', () async {
    final a = locker()..setPassword('correct horse');
    final document = noteDocumentFromLines(['Bank', 'PIN 4321']);
    final envelope = await a.seal(document, await a.newKey());
    expect(envelope.toString(), isNot(contains('4321')));

    final b = locker();
    expect(b.isUnlocked, isFalse);
    expect(await b.unlock(envelope, 'wrong'), isNull);
    expect(b.isUnlocked, isFalse);
    final key = await b.unlock(envelope, 'correct horse');
    expect(key, isNotNull);
    expect(await b.open(envelope, key!), document);
    expect(await b.keyFor(envelope), isNotNull);

    b.lockAll();
    expect(b.isUnlocked, isFalse);
    expect(await b.keyFor(envelope), isNull);
  });

  test('a password set before the first note survives locking and can be changed', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('setup'));
    final first = locker();
    await first.configurePassword(store, 'first');
    first.lockAll();
    final next = locker();
    expect(await store.anyLockedNote(), isNull);
    final check = (await next.passwordCheck(store))!;
    expect(await next.unlock(check, 'wrong'), isNull);
    expect(await next.unlock(check, 'first'), isNotNull);
    expect(await next.changePassword(store, 'wrong', 'second'), PasswordChange.wrongPassword);
    expect(await next.changePassword(store, 'first', 'second'), PasswordChange.changed);
    final updated = (await next.passwordCheck(store))!;
    expect(await next.unlock(updated, 'first'), isNull);
    expect(await next.unlock(updated, 'second'), isNotNull);
    first.dispose();
    next.dispose();
  });

  test('validating an existing legacy password promotes the check for sync', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('legacy');
    final store = await NotesStore.open(db);
    final original = locker()..setPassword('legacy');
    final check = await original.seal(const {}, await original.newKey());
    final next = locker();
    addTearDown(() async {
      original.dispose();
      next.dispose();
      await db.close();
    });
    await store.writeMeta(notePasswordCheckKey, check);
    expect(await next.validatePassword(store, password: 'wrong'), isFalse);
    expect((await store.notePasswordState()).updatedAt, isNull);
    expect(await next.unlock(check, 'legacy', store: store), isNotNull);
    expect(await next.validatePassword(store), isTrue);
    expect((await store.notePasswordState()).updatedAt, isNotNull);
    expect(await next.lockNote(store, await store.createNote()), isNotNull);
  });

  test('blob media stays with locked duplicates and recovery drafts through rotation', () async {
    final blobs = await openTestBlobs();
    final db = await newDatabaseFactoryMemory().openDatabase('locked-blobs');
    addTearDown(db.close);
    final binaries = BinaryResolver(store: Future.value(blobs));
    final store = await NotesStore.open(db, binaries: binaries);
    final a = locker();
    addTearDown(a.dispose);
    await a.configurePassword(store, 'first');

    final photo = await blobs.put(Uint8List.fromList([1, 2, 3]));
    final blur = await blobs.put(Uint8List.fromList([4, 5, 6]));
    final document = noteDocumentFromLines(['Photos']);
    final root = document['document'] as Map;
    root['data'] = {
      pageCoverAttribute: photo,
      pagePhotoAttribute: {'source': photo, 'blurred': blur, 'blur': 3.0},
    };
    (root['children'] as List).add({
      'type': 'image',
      'data': {'url': photo},
      'children': [
        {
          'type': attachmentBlockType,
          'data': {'name': 'scan.pdf', 'size': 3, 'bytes': photo},
        },
      ],
    });
    final original = await store.createNote(document: document);
    final locked = (await a.lockNote(store, original))!.note;
    expect(noteBlobIds(locked.document), isEmpty);
    expect(noteBlobIds(original.document), hasLength(2));
    final copy = (await store.duplicateNote(locked.id))!;
    final recovery = await a.quarantineDraft(store, locked, document, null);
    await blobs.delete(photo);
    await blobs.delete(blur);

    expect(await a.changePassword(store, 'first', 'second'), PasswordChange.changed);
    expect(await a.recoverLockedNote(store, recovery, null), isTrue);
    final current = (await store.note(copy.id))!;
    final clear = (await a.open(current.lock!, (await a.keyFor(current.lock!))!))!;
    expect(firstImage(clear), 'AQID');
    expect(readPageCover(clear), 'AQID');
    expect(readPagePhoto(clear), {'source': 'AQID', 'blurred': 'BAUG', 'blur': 3.0});
    expect(noteAttachmentValues(clear['document']), ['AQID']);
    expect(noteBlobIds(clear), isEmpty);

    expect(await store.removeLock(current.id, clear, expected: copy), isNull);
    expect(await blobs.has(photo), isFalse);
    final unlocked = (await store.removeLock(current.id, clear, expected: current))!;
    expect(unlocked.locked, isFalse);
    expect(firstImage(unlocked.document), blobWritesEnabled ? photo : 'AQID');
    expect(await blobs.has(photo), blobWritesEnabled);
    expect(await blobs.has(blur), blobWritesEnabled);
  });

  test('locking leaves the row clear if referenced media is missing', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('missing-locked-blob');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    final a = locker();
    addTearDown(a.dispose);
    await a.configurePassword(store, 'pw');
    final document = noteDocumentFromLines(['Missing']);
    (document['document'] as Map)['data'] = {pageCoverAttribute: 'rnblob:${'a' * 64}'};
    final note = await store.createNote(document: document);
    await expectLater(a.lockNote(store, note), throwsFormatException);
    expect((await store.note(note.id))!.toJson(), note.toJson());
  });

  test('the store keeps only the title of a locked note in the clear', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('lock'));
    final note = await store.createNote(
      document: noteDocumentFromLines(['Bank', 'PIN 4321 #money']),
    );
    final a = locker()..setPassword('pw');
    final envelope = await a.seal(note.document, await a.newKey());

    final locked = (await store.saveLocked(note.id, envelope, 'Bank'))!;
    expect(locked.locked, isTrue);
    expect(locked.title, 'Bank');
    expect(locked.plainText, isNot(contains('4321')));
    expect(locked.tags, isEmpty);
    expect(await store.search('4321'), isEmpty);
    expect((await store.anyLockedNote())?.id, note.id);

    final open = (await store.removeLock(note.id, note.document))!;
    expect(open.locked, isFalse);
    expect(open.tags, ['money']);
    expect(await store.anyLockedNote(), isNull);
  });

  test('locking a note seals its cover along with its content', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('cover'));
    final document = noteDocumentFromLines(['Trip']);
    (document['document'] as Map)['data'] = {pageCoverAttribute: 'QUJDREVGR0g='};
    final note = await store.createNote(document: document);
    final a = locker()..setPassword('pw');
    addTearDown(a.dispose);
    final key = await a.newKey();
    final envelope = await a.seal(document, key);
    final locked = (await store.saveLocked(note.id, envelope, 'Trip'))!;
    expect(readPageCover(locked.document), isNull);
    expect(readPageCover((await a.open(locked.lock!, key))!), 'QUJDREVGR0g=');
  });

  test('recovery opens an envelope with history before asking for a retired password', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('recovery-history');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    final active = locker();
    addTearDown(active.dispose);
    await active.configurePassword(store, 'old');
    final original = await store.createNote(document: noteDocumentFromLines(['Title', 'Draft']));
    final locked = (await active.lockNote(store, original))!.note;
    final recovery = await store.quarantineDraft(locked, locked.lock!);
    expect(await active.changePassword(store, 'old', 'current'), PasswordChange.changed);
    expect(
      await active.recoverLockedNote(
        store,
        recovery,
        null,
        requestPreviousPassword: () async =>
            throw StateError('Password history should open this draft'),
      ),
      isTrue,
    );
    expect(await store.lockRecoveries(), isEmpty);
    final restored = (await store.allNotes()).singleWhere((n) => n.id != original.id);
    expect(
      await active.open(restored.lock!, (await active.keyFor(restored.lock!))!),
      original.document,
    );
  });

  test('notes lock after the time in the background, also when the timer slept', () {
    final binding = TestWidgetsFlutterBinding.instance;
    void go(List<AppLifecycleState> states) =>
        states.forEach(binding.handleAppLifecycleStateChanged);
    addTearDown(binding.resetInternalState);
    var clock = DateTime(2026, 12, 24, 12);
    final locker = NoteLocker(iterations: 1, now: () => clock);
    addTearDown(locker.dispose);
    go([AppLifecycleState.resumed]);

    for (final (away, unlocked) in [
      (const Duration(seconds: 59), true),
      (const Duration(minutes: 1), false),
      (const Duration(hours: -1), false),
    ]) {
      locker.setPassword('notes');
      go([AppLifecycleState.inactive, AppLifecycleState.hidden]);
      clock = clock.add(away);
      go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
      expect(locker.isUnlocked, unlocked, reason: '$away');
    }
  });

  test('changing the password re-seals every locked note', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('pw'));
    final a = locker()..setPassword('old');
    final ids = <String>[];
    for (final title in ['Bank', 'Diary']) {
      final note = await store.createNote(document: noteDocumentFromLines([title, 'secret']));
      final envelope = await a.seal(note.document, await a.newKey());
      await store.saveLocked(note.id, envelope, title, edited: false);
      ids.add(note.id);
    }
    final before = (await store.lockedNotes()).map((n) => n.lock).toList();

    expect(await a.changePassword(store, 'wrong', 'new'), PasswordChange.wrongPassword);
    expect((await store.lockedNotes()).map((n) => n.lock).toList(), before);

    expect(await a.changePassword(store, 'old', 'new'), PasswordChange.changed);
    final after = await store.lockedNotes();
    expect(after.map((n) => n.lock), isNot(before));
    final fresh = locker();
    for (final note in after) {
      expect(await fresh.unlock(note.lock!, 'old'), isNull);
      final key = await fresh.unlock(note.lock!, 'new');
      expect((await fresh.open(note.lock!, key!))?.toString(), contains('secret'));
    }
    expect(a.isUnlocked, isTrue);
  });
}
