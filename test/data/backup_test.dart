import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/backup.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/data/sync_record.dart';
import 'package:sembast/sembast_io.dart' show databaseFactoryIo;
import 'package:sembast/sembast_memory.dart';

import '../support/test_blobs.dart';

Future<NotesStore> open(String name, int Function() now) async =>
    NotesStore.open(await newDatabaseFactoryMemory().openDatabase(name), now: now);

Map<String, Object?> photoDocument(String base64) => {
  'document': {
    'type': 'page',
    'children': [
      {
        'type': 'paragraph',
        'data': {
          'delta': [
            {'insert': 'Trip'},
          ],
        },
      },
      {
        'type': 'image',
        'data': {'url': base64},
      },
    ],
  },
};

/// Returns the wrong bytes for one blob, as a file with a damaged block does.
class _DamagedBlobs extends Fake implements BlobStore {
  _DamagedBlobs(this._blobs, this._damaged);

  final BlobStore _blobs;
  final String _damaged;

  @override
  Future<Uint8List?> get(String ref) async =>
      ref == _damaged ? Uint8List.fromList([0]) : await _blobs.get(ref);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  var now = 1000;
  int clock() => now;

  test('local text migration resumes and preserves v4 backup and sync data', () async {
    final dir = await Directory.systemTemp.createTemp('raynotes-note-text-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/notes.db';
    final notes = stringMapStoreFactory.store('notes');
    final pending = StoreRef<String, int>('pending');
    final marker = StoreRef<String, Object?>('meta').record('migration.noteText.v1');
    final line = '§漢🌿"\\\t\r\b\f\u0001' * 200;
    final body = '\n$line\nA Searchable Tail';
    final document = noteDocumentFromLines(['Title', '', line, 'A Searchable Tail']);
    const now = 1234;
    final first = Note(
      id: 'migrated-first',
      folderId: defaultFolderId,
      document: document,
      title: 'Title',
      preview: 'Preview',
      plainText: 'Title\n$body',
      tags: const [],
      createdAt: now - 2,
      updatedAt: now,
      editedAt: now - 1,
    );
    final queued = first.copyWith(id: 'queued-second');
    final custom = first.copyWith(id: 'variant-third', plainText: 'Legacy variant $body');
    var db = await databaseFactoryIo.openDatabase(path);
    addTearDown(() => db.close());
    // This older append survives an interrupted migration until the final compaction.
    await notes.record(first.id).put(db, first.toJson());
    await notes.record(first.id).put(db, first.toStoredJson());
    await marker.put(db, 'running');
    await notes.record(queued.id).put(db, queued.toJson());
    await notes.record(custom.id).put(db, custom.toJson());
    final key = SyncKey(SyncKind.note, queued.id);
    await pending.record(key.toString()).put(db, now);
    await db.close();

    db = await databaseFactoryIo.openDatabase(path);
    final store = await NotesStore.open(db);
    expect(await marker.get(db), 'done');
    expect(await notes.record(queued.id).get(db), isNot(contains('plainText')));
    expect(await notes.record(custom.id).get(db), custom.toJson());
    expect(
      (await store.search('SEARCHABLE TAIL')).map((note) => note.id),
      unorderedEquals([first.id, queued.id, custom.id]),
    );
    final outbound = (await store.pendingChanges()).where(
      (record) => record.key.kind == SyncKind.note,
    );
    expect(outbound.single.key, key);
    expect(outbound.single.updatedAt, now);
    expect(jsonEncode(outbound.single.data), jsonEncode(queued.toJson()));
    final backupAt = DateTime.utc(2026, 12, 10);
    final backup = await createBackup(store, now: backupAt);
    final archive = jsonDecode(backup) as Map;
    expect((await backupSize(store)).bytes, closeTo(utf8.encode(backup).length, 3));
    expect(archive['version'], 4);
    expect(archive['notes'], unorderedEquals([first.toJson(), queued.toJson(), custom.toJson()]));

    final saved = (await store.updateDocument(queued.id, document))!;
    expect((await notes.record(saved.id).get(db))!.containsKey('plainText'), isFalse);
    expect((await store.note(saved.id))!.plainText, queued.plainText);
    expect(await pending.record(key.toString()).get(db), now);
    await store.markSynced(key, now);
    expect(
      (await store.pendingChanges()).singleWhere((record) => record.key == key).updatedAt,
      saved.updatedAt,
    );
    await store.markSyncedBatch([
      (
        key: SyncKey(SyncKind.note, 'already-synced'),
        updatedAt: now,
        acceptedRevision: null,
        acceptedLock: null,
      ),
      (key: key, updatedAt: saved.updatedAt, acceptedRevision: null, acceptedLock: null),
    ]);
    expect(await pending.record(key.toString()).exists(db), isFalse);
    final pulled = queued.copyWith(id: 'pulled', updatedAt: saved.updatedAt + 1);
    final pulledKey = SyncKey(SyncKind.note, pulled.id);
    await store.applyRemote([
      SyncRecord(key: pulledKey, updatedAt: pulled.updatedAt, data: pulled.toJson()),
    ]);
    expect(await notes.record(pulled.id).get(db), isNot(contains('plainText')));
    expect(await pending.record(pulledKey.toString()).exists(db), isFalse);
    expect((await store.note(pulled.id))!.toJson(), pulled.toJson());
    await store.close();

    final diskRows = (await File(path).readAsLines()).map((line) => jsonDecode(line) as Map);
    final migratedFirst = diskRows.where(
      (row) => row['store'] == 'notes' && row['key'] == first.id,
    );
    expect(migratedFirst.single['value'], isNot(contains('plainText')));
  });

  test('version 4 restores exactly the referenced blobs before publishing rows', () async {
    final sourceBlobs = await openTestBlobs();
    final sourceDb = await newDatabaseFactoryMemory().openDatabase('v4-source');
    addTearDown(sourceDb.close);
    final source = await NotesStore.open(
      sourceDb,
      binaries: BinaryResolver(store: Future.value(sourceBlobs)),
    );
    final bytes = Uint8List.fromList([3, 5, 8]);
    final ref = await sourceBlobs.put(bytes);
    final attachment = await sourceBlobs.put(Uint8List.fromList([0, 17, 255, 42]));
    await sourceBlobs.put(Uint8List.fromList([42]));
    final document = photoDocument(ref);
    final root = document['document'] as Map;
    root['data'] = {
      pageCoverAttribute: ref,
      pagePhotoAttribute: {'source': ref, 'blurred': ref},
    };
    (root['children'] as List).add({
      'type': attachmentBlockType,
      'data': {'name': 'scan.pdf', 'size': 4, 'bytes': attachment},
    });
    final note = await source.createNote(document: document);
    await source.trashNote(note.id);
    final at = DateTime.utc(2026, 12, 9);
    final text = await createBackup(source, now: at);
    final json = jsonDecode(text) as Map;
    expect(json['version'], 4);
    expect(json['blobs'], {ref.substring(7): 'AwUI', attachment.substring(7): 'ABH/Kg=='});
    expect((await backupSize(source)).bytes, closeTo(utf8.encode(text).length, 3));

    final targetBlobs = await openTestBlobs();
    final targetDb = await newDatabaseFactoryMemory().openDatabase('v4-target');
    addTearDown(targetDb.close);
    final target = await NotesStore.open(
      targetDb,
      binaries: BinaryResolver(store: Future.value(targetBlobs)),
    );
    final malformed = {
      ...json,
      'blobs': {...json['blobs'] as Map, ref.substring(7): 'AAA='},
    };
    await expectLater(restoreBackup(target, jsonEncode(malformed)), throwsFormatException);
    expect(await target.note(note.id), isNull);
    final missing = {...json, 'blobs': <String, String>{}};
    await expectLater(restoreBackup(target, jsonEncode(missing)), throwsFormatException);
    expect(await target.note(note.id), isNull);

    expect(await restoreBackup(target, text), greaterThan(0));
    expect((await target.note(note.id))!.document, document);
    expect(await targetBlobs.get(ref), bytes);
    expect(await targetBlobs.get(attachment), [0, 17, 255, 42]);
  });

  test('a lost or damaged photo leaves a declared gap in the backup', () async {
    final sourceBlobs = await openTestBlobs();
    final sourceDb = await newDatabaseFactoryMemory().openDatabase('gap-source');
    addTearDown(sourceDb.close);
    final kept = await sourceBlobs.put(Uint8List.fromList([1, 2, 3]));
    final lost = await sourceBlobs.put(Uint8List.fromList([4, 5, 6]));
    final damaged = await sourceBlobs.put(Uint8List.fromList([7, 8, 9]));
    await sourceBlobs.delete(lost);
    final source = await NotesStore.open(
      sourceDb,
      binaries: BinaryResolver(store: Future.value(_DamagedBlobs(sourceBlobs, damaged))),
    );
    final notes = [
      for (final ref in [lost, kept, damaged])
        await source.createNote(document: photoDocument(ref)),
    ];
    var missing = 0;
    final at = DateTime.utc(2026, 12, 9);
    final text = await createBackup(source, now: at, onMissingMedia: (count) => missing = count);
    final json = jsonDecode(text) as Map;
    expect(missing, 2);
    expect(json['blobs'], {kept.substring(7): 'AQID'});
    expect(json['missingBlobs'], unorderedEquals([lost.substring(7), damaged.substring(7)]));
    expect((await backupSize(source)).notes, 3);

    final directory = await Directory.systemTemp.createTemp('raynotes-gap-test-');
    addTearDown(() => directory.delete(recursive: true));
    final undeclared = jsonEncode({...json}..remove('missingBlobs'));
    for (final streamed in [false, true]) {
      final targetBlobs = await openTestBlobs();
      final targetDb = await newDatabaseFactoryMemory().openDatabase('gap-target-$streamed');
      addTearDown(targetDb.close);
      final target = await NotesStore.open(
        targetDb,
        binaries: BinaryResolver(store: Future.value(targetBlobs)),
      );
      Future<int> restore(String archive) => streamed
          ? restoreBackupStream(
              target,
              Stream.value(utf8.encode(archive)),
              temporaryDirectory: directory,
            )
          : restoreBackup(target, archive);
      await expectLater(restore(undeclared), throwsFormatException);
      expect(await target.allNotes(), isEmpty);
      await restore(text);
      for (final note in notes) {
        expect((await target.note(note.id))!.document, note.document);
      }
      expect(await targetBlobs.list(), [kept]);
    }
  });

  test('a restore repairs a photo file that was damaged', () async {
    final directory = await Directory.systemTemp.createTemp('raynotes-blob-repair-');
    addTearDown(() => directory.delete(recursive: true));
    final blobs = await FileBlobStore.open(directory);
    final database = await newDatabaseFactoryMemory().openDatabase('repair');
    addTearDown(database.close);
    final store = await NotesStore.open(
      database,
      binaries: BinaryResolver(store: Future.value(blobs)),
    );
    final ref = await blobs.put(Uint8List.fromList([1, 2, 3]));
    await store.createNote(document: photoDocument(ref));
    final text = await createBackup(store, now: DateTime.utc(2026));
    final file = File('${directory.path}/blobs/${ref.substring(7)}');
    Future<int> missing() async {
      var count = 0;
      await createBackup(store, now: DateTime.utc(2026), onMissingMedia: (n) => count = n);
      return count;
    }

    await file.writeAsBytes([9, 9, 9]);
    expect(await missing(), 1);
    await restoreBackup(store, text);
    expect(await file.readAsBytes(), [1, 2, 3]);
    expect(await missing(), 0);

    await file.delete();
    await Directory(file.path).create();
    expect(await missing(), 1, reason: 'a file that cannot be read');
  });

  test('a backup without a blob store fails instead of skipping all photos', () async {
    final source = await open('no-blob-store', clock);
    await source.createNote(document: photoDocument('rnblob:${'a' * 64}'));
    await expectLater(createBackup(source, now: DateTime.utc(2026)), throwsFormatException);
    await expectLater(backupSize(source), throwsFormatException);
  });

  test('a version 3 backup still restores an inline photo without a blob store', () async {
    final source = await open('v3-source', clock);
    final note = await source.createNote(document: photoDocument('AQID'));
    final json = jsonDecode(await createBackup(source, now: DateTime.utc(2026, 12, 9))) as Map;
    json['version'] = 3;
    json.remove('blobs');
    final target = await open('v3-target', clock);
    expect(await restoreBackup(target, jsonEncode(json)), greaterThan(0));
    expect(firstImage((await target.note(note.id))!.document), 'AQID');
  });

  test('stream restore reads old v3 JSON at arbitrary UTF-8 boundaries', () async {
    final directory = await Directory.systemTemp.createTemp('raynotes-stream-test-');
    addTearDown(() => directory.delete(recursive: true));
    final source = await open('stream-v3-source', clock);
    final note = await source.createNote(document: photoDocument('AQID'));
    final archive = const JsonEncoder.withIndent('  ').convert({
      'notes': [note.copyWith(title: '測試 📝 ["\\"]').toJson()],
      'settings': {
        'pref.example': {'blobs': 'keep this text'},
      },
      'format': 'raynotes-backup',
      'version': 3,
      'folders': [],
    });
    final target = await open('stream-v3-target', clock);

    expect(
      await restoreBackupStream(
        target,
        Stream.fromIterable(utf8.encode(archive).map((byte) => [byte])),
        temporaryDirectory: directory,
      ),
      1,
    );
    expect((await target.note(note.id))!.title, '測試 📝 ["\\"]');
    expect(firstImage((await target.note(note.id))!.document), 'AQID');
    expect(await target.readMeta<Map>('pref.example'), {'blobs': 'keep this text'});
    expect(await directory.list().toList(), isEmpty);
  });

  test(
    'streamed v4 bytes match the original encoding and restore across chunk boundaries',
    () async {
      final directory = await Directory.systemTemp.createTemp('raynotes-stream-test-');
      addTearDown(() => directory.delete(recursive: true));
      final sourceBlobs = await openTestBlobs();
      final sourceDb = await newDatabaseFactoryMemory().openDatabase('stream-v4-source');
      addTearDown(sourceDb.close);
      final source = await NotesStore.open(
        sourceDb,
        binaries: BinaryResolver(store: Future.value(sourceBlobs)),
      );
      final bytes = Uint8List.fromList(List.generate(400001, (index) => index % 251));
      final ref = await sourceBlobs.put(bytes);
      final note = await source.createNote(document: photoDocument(ref));
      final at = DateTime.utc(2026, 12, 9);
      final chunks = await backupBytes(source, now: at).toList();
      expect(chunks.length, greaterThan(1));
      final archive = utf8.decode(chunks.expand((chunk) => chunk).toList());
      expect(
        archive,
        jsonEncode({
          'format': 'raynotes-backup',
          'version': 4,
          'exportedAt': at.toIso8601String(),
          'blobs': {ref.substring(7): base64Encode(bytes)},
          'folders': [for (final folder in await source.allFolders()) folder.toJson()],
          'notes': [note.toJson()],
          'recoveries': [],
          'settings': {},
        }),
      );

      final targetBlobs = await openTestBlobs();
      final targetDb = await newDatabaseFactoryMemory().openDatabase('stream-v4-target');
      addTearDown(targetDb.close);
      final target = await NotesStore.open(
        targetDb,
        binaries: BinaryResolver(store: Future.value(targetBlobs)),
      );
      final damaged = archive.replaceFirst(base64Encode(bytes), 'AAAA');
      for (final input in [damaged, archive.substring(0, archive.length - 1)]) {
        await expectLater(
          restoreBackupStream(
            target,
            Stream.value(utf8.encode(input)),
            temporaryDirectory: directory,
          ),
          throwsFormatException,
        );
        expect(await target.note(note.id), isNull);
        expect(await targetBlobs.list(), isEmpty);
        expect(await directory.list().toList(), isEmpty);
      }

      expect(
        await restoreBackupStream(
          target,
          Stream.fromIterable(chunks),
          temporaryDirectory: directory,
        ),
        greaterThan(0),
      );
      expect((await target.note(note.id))!.document, note.document);
      expect(await targetBlobs.get(ref), bytes);
      expect(await directory.list().toList(), isEmpty);
    },
  );

  test('the file name carries the date', () {
    expect(backupFileName(DateTime(2026, 12, 7)), 'Raynotes Backup 2026-12-07.raynotes');
  });

  test('export, wipe, import brings back notes, a locked note, a photo, and settings', () async {
    final source = await open('source.db', clock);
    final folder = await source.createFolder('Work');
    final plain = await source.createNote(
      folderId: folder.id,
      document: noteDocumentFromLines(['Plan', 'Ship it']),
    );
    final photo = await source.createNote(document: photoDocument('QUJDREVGR0g='));
    final locked = await source.createNote(document: noteDocumentFromLines(['Secret', 'Body']));
    final locker = NoteLocker(iterations: 1);
    final destinationLocker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    addTearDown(destinationLocker.dispose);
    await locker.configurePassword(source, 'backup password');
    await locker.lockNote(source, locked);
    final trashed = await source.createNote(document: noteDocumentFromLines(['Old']));
    await source.trashNote(trashed.id);
    await source.setSort(NoteSort.title);
    await source.setAppLock(true);

    final text = await createBackup(source, now: DateTime(2026, 12, 7));
    expect(jsonDecode(text)['settings'], {'pref.sort': 'title'});

    final target = await open('target.db', clock);
    await destinationLocker.configurePassword(target, 'current password');
    final changed = await restoreBackup(
      target,
      text,
      locker: destinationLocker,
      requestBackupPassword: (_) async => 'backup password',
    );
    expect(changed, greaterThan(0));

    for (final note in [plain, photo, trashed]) {
      final restored = (await target.note(note.id))!;
      final original = (await source.note(note.id))!;
      expect(restored.toJson(), original.toJson());
    }
    final sealed = (await target.note(locked.id))!;
    expect(sealed.plainText, 'Secret');
    expect(await locker.unlock(sealed.lock!, 'backup password'), isNull);
    final key = (await destinationLocker.keyFor(sealed.lock!))!;
    expect(await destinationLocker.open(sealed.lock!, key), locked.document);
    expect(firstImage((await target.note(photo.id))!.document), 'QUJDREVGR0g=');
    expect((await target.folder(folder.id))!.name, 'Work');
    expect(await target.sort(), NoteSort.title);
    expect(await target.appLock(), isFalse);
    expect((await target.pendingChanges()).length, greaterThanOrEqualTo(4));
  });

  test('a backup with a lost password restores the notes that are not locked', () async {
    final source = await open('lost-password-source', clock);
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    await locker.configurePassword(source, 'forgotten');
    final folder = await source.createFolder('Work');
    final plain = await source.createNote(
      folderId: folder.id,
      document: noteDocumentFromLines(['Plan']),
    );
    final locked = await source.createNote(document: noteDocumentFromLines(['Secret', 'Body']));
    await locker.lockNote(source, locked);
    final rejected = (await source.pendingChanges()).singleWhere((r) => r.key.id == locked.id);
    await source.applyRemote([], rejectedLocks: [rejected]);
    await locker.lockNote(source, await source.createNote());
    final text = await createBackup(source, now: DateTime(2026, 12, 7));
    expect((jsonDecode(text) as Map)['recoveries'], isNotEmpty);

    final target = await open('lost-password-target', clock);
    final destinationLocker = NoteLocker(iterations: 1);
    addTearDown(destinationLocker.dispose);
    await destinationLocker.configurePassword(target, 'current');
    await expectLater(
      restoreBackup(
        target,
        text,
        locker: destinationLocker,
        requestBackupPassword: (_) async => 'guess',
      ),
      throwsA(isA<WrongBackupPassword>()),
    );
    expect(await target.allNotes(), isEmpty);

    expect(await restoreBackup(target, text, skipLocked: true), greaterThan(0));
    expect((await target.allNotes()).map((note) => note.id), [plain.id]);
    expect((await target.note(plain.id))!.folderId, folder.id);
    expect(await target.lockRecoveries(), isEmpty);
    // The locked notes stay restorable when the password turns up.
    await restoreBackup(
      target,
      text,
      locker: destinationLocker,
      requestBackupPassword: (_) async => 'forgotten',
    );
    expect(await target.lockedNotes(), isNotEmpty);
  });

  test('importing again changes nothing, and the newer note wins', () async {
    final store = await open('merge.db', clock);
    final note = await store.createNote(document: noteDocumentFromLines(['Draft']));
    final text = await createBackup(store, now: DateTime(2026, 12, 7));
    expect(await restoreBackup(store, text), 0);

    now = 5000;
    await store.updateDocument(note.id, noteDocumentFromLines(['Newer']));
    await restoreBackup(store, text);
    expect((await store.note(note.id))!.title, 'Newer');

    final other = await open('older.db', clock);
    await restoreBackup(other, text);
    final newer = await createBackup(store, now: DateTime(2026, 12, 8));
    await restoreBackup(other, newer);
    expect((await other.note(note.id))!.title, 'Newer');
  });

  test(
    'a copy restores a purged note under the current password and keeps the tombstone',
    () async {
      final store = await open('copies', clock);
      final locker = NoteLocker(iterations: 1);
      addTearDown(locker.dispose);
      await locker.configurePassword(store, 'old');
      final note = await store.createNote(document: noteDocumentFromLines(['Private', 'Message']));
      await locker.lockNote(store, note);
      final text = await createBackup(store, now: DateTime(2026, 12, 7));
      await store.purgeNote(note.id);
      expect(await locker.changePassword(store, 'old', 'current'), PasswordChange.changed);
      expect(await restoreBackup(store, text), 0);

      expect(
        await restoreBackup(
          store,
          text,
          locker: locker,
          asNew: true,
          requestBackupPassword: (_) async => throw StateError('The current password has history'),
        ),
        2,
      );
      final copy = (await store.allNotes()).single;
      expect(copy.id, isNot(note.id));
      expect((await store.note(note.id))!.purged, isTrue);
      expect(copy.plainText, 'Private');
      expect(await locker.unlock(copy.lock!, 'old'), isNull);
      expect(await locker.open(copy.lock!, (await locker.keyFor(copy.lock!))!), note.document);
    },
  );

  test(
    'export waits for an in-flight transaction and includes its folder, note and prefs together',
    () async {
      final db = await newDatabaseFactoryMemory().openDatabase('backup-snapshot');
      addTearDown(db.close);
      final store = await NotesStore.open(db);
      final note = await store.createNote();
      final ready = Completer<void>();
      final release = Completer<void>();
      const folder = Folder(id: 'work', name: 'Work', createdAt: 1, updatedAt: 1);
      final write = db.transaction((txn) async {
        await stringMapStoreFactory.store('folders').record(folder.id).put(txn, folder.toJson());
        ready.complete();
        await release.future;
        await stringMapStoreFactory
            .store('notes')
            .record(note.id)
            .put(txn, note.copyWith(folderId: folder.id).toJson());
        await StoreRef<String, Object?>('meta').record('pref.sort').put(txn, 'title');
      });
      await ready.future;
      final backup = createBackup(store, now: DateTime(2026, 12, 7));
      await Future<void>.delayed(Duration.zero);
      release.complete();
      await write;
      final snapshot = jsonDecode(await backup) as Map;
      expect((snapshot['folders'] as List).any((folder) => folder['id'] == 'work'), isTrue);
      expect((snapshot['notes'] as List).single['folderId'], 'work');
      expect(snapshot['settings'], {'pref.sort': 'title'});
    },
  );

  test('recovery-only restore uses retired passwords and keeps rows quarantined', () async {
    final source = await open('quarantined-source', clock);
    final target = await open('quarantined-target', clock);
    final locker = NoteLocker(iterations: 1);
    final destination = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    addTearDown(destination.dispose);
    await locker.configurePassword(source, 'retired');
    final note = await source.createNote(document: noteDocumentFromLines(['Private', 'Only copy']));
    final locked = (await locker.lockNote(source, note))!.note;
    final rejected = (await source.pendingChanges()).singleWhere((r) => r.key.id == note.id);
    await source.applyRemote([], rejectedLocks: [rejected]);
    expect(await locker.changePassword(source, 'retired', 'archive'), PasswordChange.changed);
    expect(await source.allNotes(), isEmpty);
    final size = await backupSize(source);
    expect(size.notes, 1);

    final text = await createBackup(source, now: DateTime.utc(2026, 12, 8));
    expect(size.bytes, closeTo(utf8.encode(text).length, 3));
    expect(text, isNot(contains('Only copy')));
    await expectLater(restoreBackup(target, text), throwsFormatException);
    await destination.configurePassword(target, 'destination');
    expect(
      await restoreBackup(
        target,
        text,
        locker: destination,
        requestBackupPassword: (_) async => 'archive',
      ),
      1,
    );
    expect(await restoreBackup(target, text), 0);
    expect(await target.allNotes(), isEmpty);
    final recovery = (await target.lockRecoveries()).single;
    expect(
      recovery.note.lock![lockRevisionKey],
      passwordRevision(await target.notePasswordState()),
    );
    expect(recovery.note.lock, isNot(locked.lock));
    expect(await destination.recoverLockedNote(target, recovery, null), isTrue);
    expect(await target.lockRecoveries(), isEmpty);
    final restored = (await target.allNotes()).single;
    expect(restored.id, isNot(note.id));
    expect(
      await destination.open(restored.lock!, (await destination.keyFor(restored.lock!))!),
      note.document,
    );
  });

  test('re-exported recoveries merge once even after resealing', () async {
    final source = await open('original-recovery', clock);
    final middle = await open('reexport-source', clock);
    final originalLocker = NoteLocker(iterations: 1);
    final middleLocker = NoteLocker(iterations: 1);
    addTearDown(originalLocker.dispose);
    addTearDown(middleLocker.dispose);
    await originalLocker.configurePassword(source, 'original');
    await middleLocker.configurePassword(middle, 'middle');
    final document = noteDocumentFromLines(['Draft', 'Recover me']);
    final note = await source.createNote(document: document);
    await originalLocker.lockNote(source, note);
    final rejected = (await source.pendingChanges()).singleWhere((r) => r.key.id == note.id);
    await source.applyRemote([], rejectedLocks: [rejected]);
    final now = DateTime.utc(2026, 12, 8);

    // Simulate the original v3 archive, which did not include recoveryId.
    final old = jsonDecode(await createBackup(source, now: now)) as Map;
    (old['recoveries'] as List).single.remove('recoveryId');
    final original = jsonEncode(old);
    expect(
      await restoreBackup(
        middle,
        original,
        locker: middleLocker,
        requestBackupPassword: (_) async => 'original',
      ),
      1,
    );
    final reexported = await createBackup(middle, now: now);
    final newRecovery = (jsonDecode(reexported)['recoveries'] as List).single as Map;
    expect(newRecovery['lock']['mac'], isNot((old['recoveries'] as List).single['lock']['mac']));

    for (final reversed in [false, true]) {
      final target = await open('merge-recovery-$reversed', clock);
      final targetLocker = NoteLocker(iterations: 1);
      addTearDown(targetLocker.dispose);
      await targetLocker.configurePassword(target, 'target');
      expect(
        await restoreBackup(
          target,
          reversed ? reexported : original,
          locker: targetLocker,
          requestBackupPassword: (_) async => reversed ? 'middle' : 'original',
        ),
        1,
      );
      expect(await restoreBackup(target, reversed ? original : reexported), 0);
      final recovery = (await target.lockRecoveries()).single;
      expect(await targetLocker.recoverLockedNote(target, recovery, null), isTrue);
      final saved = (await target.allNotes()).single;
      expect(
        await targetLocker.open(saved.lock!, (await targetLocker.keyFor(saved.lock!))!),
        document,
      );
    }
  });

  test('a foreign backup envelope remains quarantined for its original password', () async {
    final source = await open('archive-account', clock);
    final foreignStore = await open('foreign-account', clock);
    final target = await open('restore-account', clock);
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    await locker.configurePassword(foreignStore, 'foreign');
    final note = await foreignStore.createNote(document: noteDocumentFromLines(['Foreign']));
    final locked = (await locker.lockNote(foreignStore, note))!.note;
    final rejected = (await foreignStore.pendingChanges()).singleWhere((r) => r.key.id == note.id);
    await locker.configurePassword(source, 'archive');
    await source.applyRemote([], rejectedLocks: [rejected]);
    final text = await createBackup(source, now: DateTime.utc(2026, 12, 8));

    await locker.configurePassword(target, 'destination');
    expect(
      await restoreBackup(
        target,
        text,
        locker: locker,
        requestBackupPassword: (_) async => 'archive',
      ),
      1,
    );
    final recovery = (await target.lockRecoveries()).single;
    expect(await target.allNotes(), isEmpty);
    expect(recovery.note.lock, locked.lock);
    expect(await locker.recoverLockedNote(target, recovery, 'foreign'), isTrue);
  });

  test('legacy locked plaintext is redacted in exports and scrubbed on open', () async {
    final dir = await Directory.systemTemp.createTemp('raynotes-upgrade-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/notes.db';
    var db = await databaseFactoryIo.openDatabase(path);
    addTearDown(() => db.close());
    final store = await NotesStore.open(db);
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    await locker.configurePassword(store, 'notes');
    final note = await store.createNote(document: noteDocumentFromLines(['Public title', 'Body']));
    final locked = (await locker.lockNote(store, note))!.note;
    final overwritten = locked.copyWith(
      document: noteDocumentFromLines(['Leaked title', 'Leaked body']),
      title: 'Leaked title',
      preview: 'Leaked preview',
      plainText: 'Leaked body',
      tags: ['leakedtag'],
    );
    // Emulate a pre-upgrade database write while the original envelope is still present.
    await stringMapStoreFactory.store('notes').record(note.id).put(db, overwritten.toJson());
    await StoreRef<String, Object?>('meta').record('migration.scrubLockedBody').delete(db);
    final backup = await createBackup(store, now: DateTime.utc(2026, 12, 8));
    expect(backup, isNot(contains('Leaked')));
    expect(backup, isNot(contains('leakedtag')));
    expect(jsonDecode(backup)['notes'].single['lock'], locked.lock);
    await db.close();

    db = await databaseFactoryIo.openDatabase(path);
    final upgraded = await NotesStore.open(db);
    final scrubbed = (await upgraded.note(note.id))!;
    expect(scrubbed.lock, locked.lock);
    expect(scrubbed.updatedAt, overwritten.updatedAt);
    expect(scrubbed.plainText, isEmpty);
    expect(scrubbed.preview, isEmpty);
    expect(scrubbed.tags, isEmpty);
    expect(jsonEncode(scrubbed.document), isNot(contains('Leaked')));
    await db.close();
    expect(await File(path).readAsString(), isNot(contains('Leaked')));
    db = await databaseFactoryIo.openDatabase(path);
  });

  test('portable backup unlocks a retired envelope using the encrypted source history', () async {
    final source = await open('retired-backup', clock);
    final target = await open('retired-restore', clock);
    final writer = NoteLocker(iterations: 1);
    final reader = NoteLocker(iterations: 1);
    addTearDown(writer.dispose);
    addTearDown(reader.dispose);
    final document = noteDocumentFromLines(['Partial rotation', 'Recovered original text']);
    await writer.configurePassword(source, 'discarded password');
    final original = (await writer.lockNote(
      source,
      await source.createNote(document: document),
    ))!.note;
    await writer.changePassword(source, 'discarded password', 'source current');
    await source.applyRemote([
      SyncRecord(
        key: SyncKey(SyncKind.note, original.id),
        updatedAt: original.updatedAt + 20,
        data: original.copyWith(updatedAt: original.updatedAt + 20).toJson(),
      ),
    ]);
    final backup = await createBackup(source, now: DateTime.utc(2026, 12, 8));
    expect(backup, isNot(contains('discarded password')));
    expect(backup, isNot(contains('Recovered original text')));
    await reader.configurePassword(target, 'destination current');
    var prompts = 0;
    await restoreBackup(
      target,
      backup,
      locker: reader,
      requestBackupPassword: (_) async {
        prompts++;
        return 'source current';
      },
    );
    final restored = (await target.note(original.id))!;
    expect(prompts, 1);
    expect(await reader.open(restored.lock!, (await reader.keyFor(restored.lock!))!), document);
  });

  test('plaintext local sync copies block an export until they are locked', () async {
    final store = await open('local-copy-backup', clock);
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    final local = await store.createNote(document: noteDocumentFromLines(['Draft', 'Local only']));
    final copy = local.copyWith(id: 'local-conflict');
    await store.mergeBackup(folders: [], notes: [copy]);
    await expectLater(
      createBackup(store, now: DateTime.utc(2026, 12, 8)),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'message', contains('local sync copies')),
      ),
    );
    await locker.configurePassword(store, 'current');
    final synced = (await locker.syncLockedCopy(store, copy))!;
    expect(isLocalSyncCopy(synced.id), isFalse);
    expect((await store.note(copy.id))!.locked, isFalse);
    final queued = (await store.pendingChanges()).singleWhere((r) => r.key.id == synced.id);
    expect(queued.data['lock'], synced.lock);
    expect(jsonEncode(queued.data), isNot(contains('Local only')));
    final sealed = (await locker.lockNote(store, copy))!.note;
    final json = jsonDecode(await createBackup(store, now: DateTime.utc(2026, 12, 8)));
    final exported = (json['notes'] as List).singleWhere((note) => note['id'] == sealed.id);
    expect(exported['lock'], sealed.lock);
    expect(exported['plainText'], '');
    expect(
      (await store.pendingChanges()).map((record) => record.key.id),
      isNot(contains(sealed.id)),
    );
  });

  test('a draft sealed before the device knows the password can recover after reopening', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('device-draft');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    final base = await store.createNote();
    final document = noteDocumentFromLines(['Previously clear', 'Local unsaved edit']);
    final recovery = await locker.quarantineDraft(store, base, document, null);
    expect(jsonEncode(recovery.note.toJson()), isNot(contains('Local unsaved edit')));
    expect((await store.pendingChanges()).where((r) => r.data['lock'] != null), isEmpty);
    const keyName = 'lock.recoveryDraftKey';
    expect(await store.readMeta<List>(keyName), isNull);
    const secure = FlutterSecureStorage();
    final secureKey = (await secure.read(key: keyName))!;
    expect(base64Decode(secureKey), hasLength(32));
    var omitted = 0;
    final text = await createBackup(
      store,
      now: DateTime.utc(2026, 12, 8),
      onOmittedDrafts: (count) {
        omitted = count;
      },
    );
    expect(omitted, 1);
    expect(jsonDecode(text)['recoveries'], isEmpty);
    expect(await locker.deviceDraftAccess(store, recovery), DeviceDraftAccess.available);

    // Move the same key back to its old location to exercise the upgrade path.
    await store.writeMeta(keyName, base64Decode(secureKey).toList());
    await secure.delete(key: keyName);
    final reopened = await NotesStore.open(db);
    expect(await reopened.readMeta<List>(keyName), isNull);
    expect(await secure.read(key: keyName), secureKey);
    final newLocker = NoteLocker(iterations: 1);
    addTearDown(newLocker.dispose);
    await newLocker.configurePassword(reopened, 'current');
    expect(
      await newLocker.recoverLockedNote(reopened, (await reopened.lockRecoveries()).single, null),
      isTrue,
    );
    final saved = (await reopened.allNotes()).singleWhere((note) => note.id != base.id);
    expect(await newLocker.open(saved.lock!, (await newLocker.keyFor(saved.lock!))!), document);
    expect(await reopened.lockRecoveries(), isEmpty);
  });

  test('device transfer keeps password drafts and allows discarding stranded drafts', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('device-transfer');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    final base = await store.createNote();
    final lost = await locker.quarantineDraft(store, base, noteDocumentFromLines(['Lost']), null);
    expect(lost.note.lock![deviceDraftLockKey], isTrue);
    await locker.configurePassword(store, 'current');
    final document = noteDocumentFromLines(['Draft that transfers']);
    final transferable = await locker.quarantineDraft(store, base, document, null);
    expect(
      transferable.note.lock![lockRevisionKey],
      passwordRevision(await store.notePasswordState()),
    );
    expect(transferable.note.lock![deviceDraftLockKey], isNull);

    // Android transfers the database and leaves its original Keystore behind.
    FlutterSecureStorage.setMockInitialValues({});
    final transferred = await NotesStore.open(db);
    expect(await locker.deviceDraftAccess(transferred, lost), DeviceDraftAccess.keyMissing);
    await transferred.deviceDraftKey(create: true);
    expect(await locker.deviceDraftAccess(transferred, lost), DeviceDraftAccess.keyMissing);
    expect(await transferred.discardDeviceDraft(transferable), isFalse);
    expect(await transferred.discardDeviceDraft(lost), isTrue);
    expect(await transferred.discardDeviceDraft(lost), isFalse);

    final reader = NoteLocker(iterations: 1);
    addTearDown(reader.dispose);
    expect(await reader.validatePassword(transferred, password: 'current'), isTrue);
    expect(await reader.recoverLockedNote(transferred, transferable, null), isTrue);
    final note = (await transferred.lockedNotes()).single;
    expect(await reader.open(note.lock!, (await reader.keyFor(note.lock!))!), document);
  });

  test('draft key migration keeps the old key until secure read-back succeeds', () async {
    const keyName = 'lock.recoveryDraftKey';
    final db = await newDatabaseFactoryMemory().openDatabase('draft-key-read-back');
    addTearDown(db.close);
    final legacy = List<int>.filled(32, 17);
    await StoreRef<String, Object?>('meta').record(keyName).put(db, legacy);
    final storage = _DelayedDraftStorage();
    final opened = await NotesStore.open(db, draftStorage: storage);
    expect(await opened.readMeta<List>(keyName), legacy);
    expect(await opened.deviceDraftKey(), legacy);
    expect(await opened.readMeta<bool>('migration.compactDraftKey'), isNull);

    storage.readBack = true;
    expect(await opened.deviceDraftKey(create: true), legacy);
    expect(await opened.readMeta<List>(keyName), isNull);
    expect(await storage.read(key: keyName), base64Encode(legacy));
  });

  test('copy restore remaps the folder tree and leaves all live folder records alone', () async {
    final store = await open('folder-copies', clock);
    final parent = await store.createFolder('Live name');
    final child = await store.createFolder('Live child');
    final doomed = await store.createFolder('Keep this folder');
    final note = await store.createNote(
      folderId: child.id,
      document: noteDocumentFromLines(['Copy me']),
    );
    final before = {for (final folder in await store.allFolders()) folder.id: folder.toJson()};
    final backup = jsonEncode({
      'format': 'raynotes-backup',
      'version': 1,
      'folders': [
        (await store.folder(defaultFolderId))!.toJson(),
        parent.copyWith(name: 'Backup name', updatedAt: parent.updatedAt + 1).toJson(),
        child.copyWith(parentId: () => parent.id, updatedAt: child.updatedAt + 1).toJson(),
        doomed.copyWith(removed: true, updatedAt: doomed.updatedAt + 1).toJson(),
      ],
      'notes': [note.toJson()],
    });
    await restoreBackup(store, backup, asNew: true);
    for (final entry in before.entries) {
      expect((await store.folder(entry.key))!.toJson(), entry.value);
    }
    final copy = (await store.allNotes()).singleWhere((restored) => restored.id != note.id);
    final copiedChild = (await store.folder(copy.folderId))!;
    final copiedParent = (await store.folder(copiedChild.parentId!))!;
    final root = (await store.folder(copiedParent.parentId!))!;
    expect(root.name, 'Restored Notes');
    expect(copiedParent.name, 'Backup name');
    expect(copiedChild.name, child.name);
    expect([copiedParent.id, copiedChild.id, root.id], everyElement(isNot(isIn(before.keys))));
    expect((await store.allFolders()).length, before.length + 3);
  });

  test('a file that is not a backup is refused', () async {
    final store = await open('bad.db', clock);
    expect(() => restoreBackup(store, 'hello'), throwsFormatException);
    expect(() => restoreBackup(store, '{"format":"other"}'), throwsFormatException);
    expect(
      () => restoreBackup(store, '{"format":"raynotes-backup","version":1,"folders":1}'),
      throwsFormatException,
    );
  });

  test('storage counts locally stored blobs once and includes each note’s media', () async {
    final support = await Directory.systemTemp.createTemp('raynotes-storage-');
    addTearDown(() => support.delete(recursive: true));
    final blobs = await FileBlobStore.open(support);
    final photo = await blobs.put(Uint8List.fromList([1, 2, 3]));
    final background = await blobs.put(Uint8List.fromList([4, 5]));
    final attachment = await blobs.put(Uint8List.fromList([6, 7, 8, 9]));
    await blobs.put(Uint8List.fromList([10])); // No note references this blob.
    final missing = 'rnblob:${'0' * 64}';

    final doc = photoDocument(photo);
    final root = doc['document'] as Map;
    root['data'] = {
      pageCoverAttribute: photo,
      pagePhotoAttribute: {'source': background, 'blurred': missing},
    };
    (root['children'] as List).add({
      'type': attachmentBlockType,
      'data': {'name': 'attachment.txt', 'size': 4, 'bytes': attachment},
    });

    final store = await open('blob-storage.db', clock);
    final first = await store.createNote(document: doc);
    final second = await store.createNote(document: photoDocument(photo));
    final inlineOnly = await measureStorage(store);
    final usage = await measureStorage(store, binaries: BinaryResolver(store: Future.value(blobs)));
    expect(usage.photos, 3);
    expect(usage.photoBytes, 5);
    expect(usage.noteBytes, inlineOnly.noteBytes + 5);
    int sizeFor(StorageUsage usage, String id) =>
        usage.noteSizes.singleWhere((n) => n.id == id).bytes;
    expect(sizeFor(usage, first.id), sizeFor(inlineOnly, first.id) + 9);
    expect(sizeFor(usage, second.id), sizeFor(inlineOnly, second.id) + 3);
  });

  test('storage counts notes, photos, folders and deleted notes', () async {
    final store = await open('storage.db', clock);
    await store.createNote(document: photoDocument('QUJDREVGR0g='));
    final gone = await store.createNote();
    await store.trashNote(gone.id);
    await store.createFolder('Work');
    final usage = await measureStorage(store);
    expect(usage.notes, 1);
    expect(usage.deleted, 1);
    expect(usage.photos, 1);
    expect(usage.photoBytes, 9);
    expect(usage.folders, 2);
    expect(usage.noteBytes, greaterThan(0));
  });
}

class _DelayedDraftStorage extends FlutterSecureStorage {
  bool readBack = false;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => readBack ? super.read(key: key) : null;
}
