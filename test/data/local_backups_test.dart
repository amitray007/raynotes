import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/local_backups.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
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
