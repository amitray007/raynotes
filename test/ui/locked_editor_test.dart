import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/data/sync_record.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:sembast/sembast_memory.dart';

class _DelayedLocker extends NoteLocker {
  _DelayedLocker() : super(iterations: 1);

  Completer<NoteKey?>? nextKey;

  @override
  Future<NoteKey?> keyFor(Map<String, Object?> envelope) {
    final request = nextKey;
    nextKey = null;
    return request?.future ?? super.keyFor(envelope);
  }
}

void main() {
  testWidgets('typed text waits in memory for the locked note’s new password', (tester) async {
    final local = _DelayedLocker()..setPassword('old password');
    final remote = NoteLocker(iterations: 1)..setPassword('new password');
    final (db, store, original, incoming, remoteKey) = (await tester.runAsync(() async {
      final db = await newDatabaseFactoryMemory().openDatabase('locked-editor.db');
      final store = await NotesStore.open(db);
      await store.setReduceTransparency(true);
      final document = noteDocumentFromLines(['Private note', 'Original body']);
      final note = await store.createNote(document: document);
      final original = (await store.saveLocked(
        note.id,
        await local.seal(document, await local.newKey()),
        note.title,
      ))!;
      final remoteKey = await remote.newKey();
      final envelope = await remote.seal(document, remoteKey);
      final incoming = original.copyWith(
        updatedAt: original.updatedAt + 10,
        editedAt: original.editedAt + 10,
        lock: () => envelope,
      );
      return (db, store, original, incoming, remoteKey);
    }))!;
    final sync = SyncEngine(store);
    addTearDown(() async {
      sync.dispose();
      local.dispose();
      remote.dispose();
      await db.close();
    });

    await tester.pumpWidget(RaynotesApp(store: store, sync: sync, locker: local));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Private note'));
    await tester.pumpAndSettle();

    final editorFinder = find.byType(AppFlowyEditor);
    expect(editorFinder, findsOneWidget);
    final editor = tester.widget<AppFlowyEditor>(editorFinder).editorState;
    final waiting = Completer<NoteKey?>();
    local.nextKey = waiting;
    await tester.runAsync(
      () => store.applyRemote([
        SyncRecord(
          key: SyncKey(SyncKind.note, original.id),
          updatedAt: incoming.updatedAt,
          data: incoming.toJson(),
        ),
      ]),
    );
    await tester.pump();
    expect(local.nextKey, isNull);

    const edit = 'Keep this unsaved text. ';
    final body = editor.getNodeAtPath([1])!;
    await editor.apply(editor.transaction..insertText(body, 0, edit));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(editorFinder, findsNothing);
    waiting.complete(null);
    expect(find.text('Unlock to save'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('View Note'), findsOneWidget);

    await tester.tap(find.text('View Note'));
    await tester.pumpAndSettle();
    expect(find.text('Enter Password'), findsOneWidget);
    await tester.enterText(find.byType(CupertinoTextField), 'new password');
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final saved = (await tester.runAsync(() => store.note(original.id)))!;
    expect(saved.locked, isTrue);
    expect(saved.plainText, 'Private note');
    final clear = (await tester.runAsync(() => remote.open(saved.lock!, remoteKey)))!;
    expect(readNoteText(clear).plainText, contains('${edit}Original body'));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
