import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:raynotes/data/backup.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/local_backups.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

import '../support/test_blobs.dart';

Map<String, Object?> _photo(String ref) => {
  'document': {
    'type': 'page',
    'children': [
      {
        'type': 'image',
        'data': {'url': ref},
      },
    ],
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late NotesStore store;
  late LocalBackups backups;
  final first = DateTime.utc(2026, 12, 8);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('raynotes-local-backup-test-');
    store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('source.db'));
    backups = LocalBackups(store, directory: () async => directory);
  });

  tearDown(() => directory.delete(recursive: true));

  test('Off, Daily and Weekly schedules check the last successful archive', () async {
    expect(await backups.backupIfDue(BackupSchedule.off, first), isNull);
    expect(await backups.list(), isEmpty);
    expect(await backups.backupIfDue(BackupSchedule.daily, first), isNotNull);
    expect(
      await backups.backupIfDue(BackupSchedule.daily, first.add(const Duration(hours: 23))),
      isNull,
    );
    expect(
      await backups.backupIfDue(BackupSchedule.daily, first.add(const Duration(days: 1))),
      isNotNull,
    );
    expect(
      await backups.backupIfDue(BackupSchedule.weekly, first.add(const Duration(days: 7))),
      isNull,
    );
    expect(
      await backups.backupIfDue(BackupSchedule.weekly, first.add(const Duration(days: 8))),
      isNotNull,
    );
    expect(await backups.list(), hasLength(3));
  });

  test(
    'archive omission warnings survive reopening and a complete backup clears the latest warning',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final locker = NoteLocker(iterations: 1);
      addTearDown(locker.dispose);
      await backups.backupNow(first);
      final note = await store.createNote();
      final recovery = await locker.quarantineDraft(
        store,
        note,
        noteDocumentFromLines(['Draft']),
        null,
      );
      final manual = await backups.backupNow(first.add(const Duration(hours: 1)));
      expect(manual.omittedDrafts, 1);
      final scheduled = await backups.backupIfDue(
        BackupSchedule.daily,
        first.add(const Duration(hours: 25)),
      );
      expect(scheduled?.omittedDrafts, 1);
      final reopened = LocalBackups(store, directory: () async => directory);
      final files = await reopened.list();
      expect(files.map((file) => file.omittedDrafts), [1, 1, 0]);
      expect(files.first.createdAt.toUtc(), first.add(const Duration(hours: 25)));
      final archive = jsonDecode(await reopened.read(files.first)) as Map;
      expect(archive['recoveries'], isEmpty);
      expect(archive['omittedDrafts'], 1);
      expect(await store.lockRecoveries(), hasLength(1));

      await locker.configurePassword(store, 'notes');
      expect(await locker.recoverLockedNote(store, recovery, null), isTrue);
      await reopened.backupNow(first.add(const Duration(hours: 26)));
      expect((await backups.list()).map((file) => file.omittedDrafts), [0, 1, 1, 0]);
    },
  );

  test('scheduled archives keep quarantined ciphertext for recovery after reinstall', () async {
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    await locker.configurePassword(store, 'notes');
    final note = await store.createNote(document: noteDocumentFromLines(['Private', 'Only copy']));
    await locker.lockNote(store, note);
    final rejected = (await store.pendingChanges()).singleWhere((r) => r.key.id == note.id);
    await store.applyRemote([], rejectedLocks: [rejected]);
    final archive = (await backups.backupIfDue(BackupSchedule.daily, first))!;
    final text = await backups.read(archive);
    expect(text, isNot(contains('Only copy')));
    final db = await newDatabaseFactoryMemory().openDatabase('after-reinstall');
    addTearDown(db.close);
    final restored = await NotesStore.open(db);
    await locker.configurePassword(restored, 'new notes password');
    await restoreBackupStream(
      restored,
      backups.openRead(archive),
      temporaryDirectory: directory,
      locker: locker,
      requestBackupPassword: (_) async => 'notes',
    );
    expect(await restored.allNotes(), isEmpty);
    final recovery = (await restored.lockRecoveries()).single;
    expect(await locker.recoverLockedNote(restored, recovery, null), isTrue);
  });

  test('keeps the five newest archives and coalesces overlapping requests', () async {
    await Future.wait([backups.backupNow(first), backups.backupIfDue(BackupSchedule.daily, first)]);
    expect(await backups.list(), hasLength(1));
    for (var day = 1; day <= 6; day++) {
      await backups.backupNow(first.add(Duration(days: day)));
    }
    final reopened = LocalBackups(store, directory: () async => directory);
    final files = await reopened.list();
    expect(files, hasLength(localBackupLimit));
    expect(files.first.createdAt.toUtc(), first.add(const Duration(days: 6)));
    expect(files.last.createdAt.toUtc(), first.add(const Duration(days: 2)));
  });

  test('rotation keeps the last backup that holds every photo', () async {
    final blobs = await openTestBlobs();
    final database = await newDatabaseFactoryMemory().openDatabase('photos.db');
    addTearDown(database.close);
    final photos = await NotesStore.open(
      database,
      binaries: BinaryResolver(store: Future.value(blobs)),
    );
    final ref = await blobs.put(Uint8List.fromList([1, 2, 3]));
    await photos.createNote(document: _photo(ref));
    final local = LocalBackups(photos, directory: () async => directory);
    await local.backupNow(first);
    await local.backupNow(first.add(const Duration(days: 1)));
    await blobs.delete(ref);
    for (var day = 2; day <= 8; day++) {
      final saved = await local.backupNow(first.add(Duration(days: day)));
      expect(saved.missingMedia, 1);
    }
    final files = await local.list();
    expect(files.map((file) => file.missingMedia), [1, 1, 1, 1, 1, 0]);
    expect(files.last.createdAt.toUtc(), first.add(const Duration(days: 1)));

    await blobs.put(Uint8List.fromList([1, 2, 3]));
    await local.backupNow(first.add(const Duration(days: 9)));
    expect((await local.list()).map((file) => file.missingMedia), [0, 1, 1, 1, 1]);
  });

  test('rotation keeps the only copy of a photo that was lost later', () async {
    final blobs = await openTestBlobs();
    final database = await newDatabaseFactoryMemory().openDatabase('two-photos.db');
    addTearDown(database.close);
    final photos = await NotesStore.open(
      database,
      binaries: BinaryResolver(store: Future.value(blobs)),
    );
    final local = LocalBackups(photos, directory: () async => directory);
    for (var day = 0; day < 2; day++) {
      final ref = await blobs.put(Uint8List.fromList([day]));
      await photos.createNote(document: _photo(ref));
      await local.backupNow(first.add(Duration(days: day)));
      await blobs.delete(ref);
    }
    for (var day = 2; day <= 9; day++) {
      await local.backupNow(first.add(Duration(days: day)));
    }
    expect((await local.list()).map((file) => file.missingMedia), [2, 2, 2, 2, 2, 1, 0]);
  });

  test('chosen folder persists and is used for manual and scheduled backups', () async {
    const channel = MethodChannel('raynotes/backup-folder');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final files = <String, String>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'pick':
          return {'name': 'Documents', 'uri': 'tree'};
        case 'list':
          expect(call.arguments, 'tree');
          return {for (final name in files.keys) name: name};
        case 'write':
          expect(call.arguments['tree'], 'tree');
          final name = call.arguments['name'] as String;
          files[name] = await File(call.arguments['file'] as String).readAsString();
          return name;
        case 'copy':
          final cached = File('${directory.path}/cached-backup');
          await cached.writeAsString(files[call.arguments]!);
          return cached.path;
        default:
          throw StateError(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await store.createNote(document: noteDocumentFromLines(['A photo journal']));
    final size = await backupSize(store);
    expect(size.notes, 1);
    expect(await backups.destinationLabel(), 'App Folder');
    expect(await backups.usesAppFolder(), isTrue);
    final original = await backups.backupNow(first);
    await backups.chooseFolder();
    final reopened = LocalBackups(store, directory: () async => directory);
    expect(await reopened.destinationLabel(), 'Documents');
    expect(await reopened.usesAppFolder(), isFalse);
    expect(await reopened.list(), isEmpty);
    await reopened.backupNow(first);
    await reopened.backupIfDue(BackupSchedule.daily, first.add(const Duration(days: 1)));
    final shared = await reopened.list();
    expect(shared, hasLength(2));
    final text = await reopened.read(shared.first);
    expect(text, contains('A photo journal'));
    expect((size.bytes - utf8.encode(text).length).abs(), lessThan(6));
    await reopened.useAppFolder();
    expect((await reopened.list()).single.createdAt, original.createdAt);
    expect(files, hasLength(2));
  });

  test('restoring a local backup recovers missing notes and keeps newer versions', () async {
    final missing = await store.createNote(document: noteDocumentFromLines(['Missing']));
    final existing = await store.createNote(document: noteDocumentFromLines(['Older']));
    final archive = await backups.backupNow(first);
    await store.updateDocument(existing.id, noteDocumentFromLines(['Newer']));

    final target = await NotesStore.open(
      await newDatabaseFactoryMemory().openDatabase('target.db'),
    );
    await target.applyRemote(
      (await store.pendingChanges()).where((record) => record.key.id != missing.id),
    );
    final restore = LocalBackups(target, directory: () async => directory);
    expect(await restore.restore(archive), 1);
    expect((await target.note(missing.id))?.title, 'Missing');
    expect((await target.note(existing.id))?.title, 'Newer');
    expect(await restore.restore(archive), 0);
  });
}
