import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/ui/editor/note_editor_screen.dart';
import 'package:raynotes/ui/note_actions.dart';
import 'package:sembast/sembast_memory.dart';

Future<NotesStore> memoryStore(String name) async {
  final db = await newDatabaseFactoryMemory().openDatabase(name);
  addTearDown(db.close);
  final store = await NotesStore.open(db);
  await store.setReduceTransparency(true);
  return store;
}

Future<void> mountStore(WidgetTester tester, NotesStore store, NoteLocker locker) async {
  final sync = SyncEngine(store);
  addTearDown(sync.dispose);
  await tester.pumpWidget(RaynotesApp(store: store, sync: sync, locker: locker));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('unlock after remote rotation recovers the dirty draft as a sealed copy', (
    tester,
  ) async {
    final local = NoteLocker(iterations: 1);
    final remote = NoteLocker(iterations: 1);
    addTearDown(local.dispose);
    addTearDown(remote.dispose);
    final (store, peer, original) = (await tester.runAsync(() async {
      final store = await memoryStore('locked-editor');
      final peer = await memoryStore('rotating-editor');
      await local.configurePassword(store, 'old password');
      final document = noteDocumentFromLines(['Private note', 'Original body']);
      final note = await store.createNote(document: document);
      final original = (await local.lockNote(store, note))!.note;
      await peer.applyRemote(await store.pendingChanges());
      expect(await remote.validatePassword(peer, password: 'old password'), isTrue);
      return (store, peer, original);
    }))!;

    await mountStore(tester, store, local);
    await tester.tap(find.text('All Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Private note'));
    await tester.pumpAndSettle();

    final editorFinder = find.byType(AppFlowyEditor);
    final editor = tester.widget<AppFlowyEditor>(editorFinder).editorState;
    const edit = 'Keep this unsaved text. ';
    await editor.apply(editor.transaction..insertText(editor.getNodeAtPath([1])!, 0, edit));
    await tester.pump();
    expect(editor.getNodeAtPath([1])!.delta!.toPlainText(), '${edit}Original body');

    final document = noteDocumentFromLines(['Private note', 'New remote body']);
    await tester.runAsync(() async {
      final incoming = (await peer.note(original.id))!;
      final key = (await remote.keyFor(incoming.lock!))!;
      await peer.saveLocked(
        original.id,
        await remote.seal(document, key),
        original.title,
        expected: incoming,
      );
      expect(
        await remote.changePassword(peer, 'old password', 'new password'),
        PasswordChange.changed,
      );
      await store.applyRemote(await peer.pendingChanges());
    });
    await tester.pump(const Duration(milliseconds: 400));
    for (var frame = 0; frame < 10 && editorFinder.evaluate().isNotEmpty; frame++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(editorFinder, findsNothing);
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

    final notes = (await tester.runAsync(store.allNotes))!;
    final saved = notes.singleWhere((note) => note.id == original.id);
    final recovered = notes.singleWhere((note) => note.id != original.id);
    expect(saved.lock, (await tester.runAsync(() => peer.note(original.id)))!.lock);
    expect(recovered.locked, isTrue);
    expect(recovered.plainText, 'Private note');
    final clear = (await tester.runAsync(
      () async => remote.open(recovered.lock!, (await remote.keyFor(recovered.lock!))!),
    ))!;
    expect(readNoteText(clear).plainText, contains('${edit}Original body'));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a new cover-only note survives editor exit', (tester) async {
    final store = (await tester.runAsync(() => memoryStore('cover-editor')))!;
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    await mountStore(tester, store, locker);

    final context = tester.element(find.text('All Notes'));
    unawaited(createAndOpenNote(context));
    await tester.pumpAndSettle();
    final noteId = tester.widget<NoteEditorScreen>(find.byType(NoteEditorScreen)).noteId;
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    const cover =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg==';
    await editor.apply(
      editor.transaction..updateNode(editor.document.root, {pageCoverAttribute: cover}),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(readPageCover((await tester.runAsync(() => store.note(noteId)))!.document), cover);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditorScreen), findsNothing);
    final saved = (await tester.runAsync(() => store.note(noteId)))!;
    expect(saved.visible, isTrue);
    expect(saved.plainText, isEmpty);
    expect(readPageCover(saved.document), cover);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
