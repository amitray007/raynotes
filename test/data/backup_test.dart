import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/backup.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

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

void main() {
  var now = 1000;
  int clock() => now;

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
    const envelope = {'v': 1, 'salt': 'c2FsdA==', 'data': 'c2VhbGVk'};
    await source.saveLocked(locked.id, envelope, 'Secret');
    final trashed = await source.createNote(document: noteDocumentFromLines(['Old']));
    await source.trashNote(trashed.id);
    await source.setSort(NoteSort.title);
    await source.setAppLock(true);

    final text = await createBackup(source, now: DateTime(2026, 12, 7));
    expect(jsonDecode(text)['settings'], {'pref.sort': 'title'});

    final target = await open('target.db', clock);
    final changed = await restoreBackup(target, text);
    expect(changed, greaterThan(0));

    for (final note in [plain, photo, locked, trashed]) {
      final restored = (await target.note(note.id))!;
      final original = (await source.note(note.id))!;
      expect(restored.toJson(), original.toJson());
    }
    expect((await target.note(locked.id))!.lock, envelope);
    expect((await target.note(locked.id))!.plainText, 'Secret');
    expect(firstImage((await target.note(photo.id))!.document), 'QUJDREVGR0g=');
    expect((await target.folder(folder.id))!.name, 'Work');
    expect(await target.sort(), NoteSort.title);
    expect(await target.appLock(), isFalse);
    expect((await target.pendingChanges()).length, greaterThanOrEqualTo(4));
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

  test('a file that is not a backup is refused', () async {
    final store = await open('bad.db', clock);
    expect(() => restoreBackup(store, 'hello'), throwsFormatException);
    expect(() => restoreBackup(store, '{"format":"other"}'), throwsFormatException);
    expect(
      () => restoreBackup(store, '{"format":"raynotes-backup","version":1,"folders":1}'),
      throwsFormatException,
    );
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
