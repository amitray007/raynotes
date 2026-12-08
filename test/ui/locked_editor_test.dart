import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/data/sync_record.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/ui/editor/editor_toolbar.dart';
import 'package:raynotes/ui/editor/note_editor_screen.dart';
import 'package:raynotes/ui/note_actions.dart';
import 'package:raynotes/ui/widgets/glass.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

class _PausingLocker extends NoteLocker {
  _PausingLocker() : super(iterations: 1);

  Completer<NoteKey?>? nextKey;

  @override
  Future<NoteKey?> keyFor(Map<String, Object?> envelope) {
    final pending = nextKey;
    nextKey = null;
    return pending?.future ?? super.keyFor(envelope);
  }
}

class _DraftGateLocker extends NoteLocker {
  _DraftGateLocker() : super(iterations: 1);

  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<LockRecovery> quarantineDraft(
    NotesStore store,
    Note base,
    Map<String, Object?> document,
    NoteKey? key,
  ) async {
    started.complete();
    await release.future;
    return super.quarantineDraft(store, base, document, key);
  }
}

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

Future<void> _waitFor(WidgetTester tester, Finder target) async {
  for (var frame = 0; frame < 10 && target.evaluate().isEmpty; frame++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(target, findsOneWidget);
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets('the entrance shows chrome and follows the current document before editing', (
    tester,
  ) async {
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    final (store, base) = (await tester.runAsync(() async {
      final store = await memoryStore('editor-entrance');
      await store.setAutoSave(false);
      final note = await store.createNote(
        document: noteDocumentFromLines(['Old document', 'Body during entry']),
      );
      return (store, note);
    }))!;

    await mountStore(tester, store, locker);
    unawaited(openNote(tester.element(find.text('All Notes')), base.id));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final screen = find.byType(NoteEditorScreen);
    final route = ModalRoute.of(tester.element(screen))!;
    final editor = find.byType(AppFlowyEditor);
    expect(route.animation!.status, AnimationStatus.forward);
    expect(editor, findsOneWidget);
    expect(find.text('Old document', findRichText: true), findsOneWidget);
    expect(find.text('Body during entry', findRichText: true), findsOneWidget);
    final buttons = find.descendant(of: screen, matching: find.byType(BarIcon));
    final chrome = tester.widgetList<BarIcon>(buttons);
    final viewWidth = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(tester.getRect(buttons.first).left, greaterThan(0));
    expect(tester.getRect(buttons.last).right, lessThanOrEqualTo(viewWidth));
    expect(chrome.where((icon) => icon.onPressed != null).map((icon) => icon.label), [
      'Share',
      'More',
    ]);
    final loader = find.descendant(of: screen, matching: find.byType(CupertinoActivityIndicator));
    expect(loader, findsNothing);
    expect(find.descendant(of: screen, matching: find.byType(IdleToolbar)), findsOneWidget);
    chrome.first.onPressed!();
    await tester.pump();

    final updatedAt = base.updatedAt + 100;
    final newer = base.copyWith(
      document: noteDocumentFromLines(['Current document']),
      title: 'Current document',
      plainText: 'Current document',
      updatedAt: updatedAt,
      editedAt: updatedAt,
    );
    expect(
      await tester.runAsync(
        () => store.applyRemote([
          SyncRecord(
            key: SyncKey(SyncKind.note, base.id),
            updatedAt: updatedAt,
            data: newer.toJson(),
          ),
        ]),
      ),
      1,
    );
    await tester.pump();
    expect(editor, findsOneWidget);
    expect(find.text('Old document', findRichText: true), findsNothing);
    expect(find.text('Current document', findRichText: true), findsOneWidget);
    final entranceEditor = tester.state(editor);
    await tester.pump(route.transitionDuration);
    expect(route.animation!.isCompleted, isTrue);
    expect(tester.state(editor), same(entranceEditor));

    await tester.pumpAndSettle();
    final state = tester.widget<AppFlowyEditor>(editor).editorState;
    expect(state.getNodeAtPath([0])!.delta!.toPlainText(), 'Current document');
    expect(find.text('Copy as Markdown'), findsOneWidget);
    expect(loader, findsNothing);
    await state.apply(state.transaction..insertText(state.getNodeAtPath([0])!, 0, 'Unsent '));
    await tester.pump();
    expect(find.text('Unsent Current document', findRichText: true), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Copy as Markdown'), findsNothing);
    expect(editor, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('locking during the slide removes the clear preview', (tester) async {
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    final (store, note) = (await tester.runAsync(() async {
      final store = await memoryStore('editor-preview-lock');
      await locker.configurePassword(store, 'notes password');
      final note = await store.createNote(
        document: noteDocumentFromLines(['Private note', 'Clear preview']),
      );
      return (store, note);
    }))!;
    await mountStore(tester, store, locker);

    unawaited(openNote(tester.element(find.text('All Notes')), note.id));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Clear preview', findRichText: true), findsOneWidget);

    await tester.runAsync(() async {
      expect(await locker.lockNote(store, note), isNotNull);
      locker.lockAll();
    });
    await tester.pump();
    expect(find.text('Clear preview', findRichText: true), findsNothing);

    await tester.pumpAndSettle();
    await _waitFor(tester, find.text('View Note'));
    expect(find.byType(AppFlowyEditor), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    // Drain Sembast's cooperative query yield even with no frame queued.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a sync update supersedes a locked snapshot while its key is loading', (
    tester,
  ) async {
    final locker = _PausingLocker();
    addTearDown(locker.dispose);
    final (store, base, key, incoming) = (await tester.runAsync(() async {
      final store = await memoryStore('editor-opening-locked');
      await locker.configurePassword(store, 'notes password');
      final clear = await store.createNote(
        document: noteDocumentFromLines(['Private note', 'Old body']),
      );
      final locked = (await locker.lockNote(store, clear))!;
      final updatedAt = locked.note.updatedAt + 100;
      final document = noteDocumentFromLines(['Private note', 'Synced body']);
      final envelope = {
        ...await locker.seal(document, locked.key),
        lockRevisionKey: locked.note.lock![lockRevisionKey],
      };
      final incoming = locked.note.copyWith(
        lock: () => envelope,
        updatedAt: updatedAt,
        editedAt: updatedAt,
      );
      return (store, locked.note, locked.key, incoming);
    }))!;

    await mountStore(tester, store, locker);
    final pending = Completer<NoteKey?>();
    locker.nextKey = pending;
    unawaited(openNote(tester.element(find.text('All Notes')), base.id));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final route = ModalRoute.of(tester.element(find.byType(NoteEditorScreen)))!;
    final loader = find.byType(CupertinoActivityIndicator);
    expect(loader, findsNothing);
    await tester.pump(route.transitionDuration);
    await _waitFor(tester, loader);
    expect(locker.nextKey, isNull);
    expect(find.byType(AppFlowyEditor), findsNothing);
    expect(
      await tester.runAsync(
        () => store.applyRemote([
          SyncRecord(
            key: SyncKey(SyncKind.note, base.id),
            updatedAt: incoming.updatedAt,
            data: incoming.toJson(),
          ),
        ]),
      ),
      1,
    );

    final updatedKey = Completer<NoteKey?>();
    locker.nextKey = updatedKey;
    pending.complete(key);
    await tester.pump();
    for (var frame = 0; frame < 10 && locker.nextKey != null; frame++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final editorFinder = find.byType(AppFlowyEditor);
    expect(locker.nextKey, isNull);
    expect(editorFinder, findsNothing);

    updatedKey.complete(key);
    await tester.pumpAndSettle();
    final editor = tester.widget<AppFlowyEditor>(editorFinder).editorState;
    expect(editor.getNodeAtPath([1])!.delta!.toPlainText(), 'Synced body');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a quick pop saves a new note entered during the slide with auto-save off', (
    tester,
  ) async {
    final (store, placeholder) = (await tester.runAsync(() async {
      final store = await memoryStore('editor-quick-pop');
      await store.setAutoSave(false);
      return (store, await store.createNote());
    }))!;
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    await mountStore(tester, store, locker);

    unawaited(openNote(tester.element(find.text('All Notes')), placeholder.id, isNew: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await _waitFor(tester, find.byType(AppFlowyEditor));
    final screen = find.byType(NoteEditorScreen);
    final route = ModalRoute.of(tester.element(screen))!;
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    final title = editor.getNodeAtPath([0])!;
    await editor.apply(editor.transaction..insertText(title, 0, 'Saved during entry'));
    await tester.pump();

    expect(route.animation!.status, AnimationStatus.forward);
    expect((await tester.runAsync(() => store.note(placeholder.id)))!.plainText, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(screen, findsNothing);
    final saved = (await tester.runAsync(() => store.note(placeholder.id)))!;
    expect(saved.visible, isTrue);
    expect(saved.plainText, 'Saved during entry');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
    await _waitFor(tester, find.byType(AppFlowyEditor));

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
    expect(find.text('View Note'), findsOneWidget);
    expect((await tester.runAsync(store.lockRecoveries))!, isNotEmpty);
    expect((await tester.runAsync(store.allNotes))!.map((note) => note.id), [original.id]);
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
    await _waitFor(tester, find.byType(AppFlowyEditor));
    final reopened = tester.widget<AppFlowyEditor>(editorFinder).editorState;
    expect(reopened.getNodeAtPath([1])!.delta!.toPlainText(), 'New remote body');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Back waits for the sealed draft receipt and then leaves without a password', (
    tester,
  ) async {
    final locker = _DraftGateLocker();
    final remote = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    addTearDown(remote.dispose);
    final (store, peer, base) = (await tester.runAsync(() async {
      final store = await memoryStore('draft-receipt');
      final peer = await memoryStore('draft-peer');
      await store.setAutoSave(false);
      final note = await store.createNote(document: noteDocumentFromLines(['Title', 'Original']));
      await peer.applyRemote(await store.pendingChanges());
      await remote.configurePassword(peer, 'remote password');
      return (store, peer, note);
    }))!;
    await mountStore(tester, store, locker);
    unawaited(openNote(tester.element(find.text('All Notes')), base.id));
    await tester.pumpAndSettle();
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    await editor.apply(editor.transaction..insertText(editor.getNodeAtPath([1])!, 0, 'Draft '));

    await tester.runAsync(() async {
      await remote.lockNote(peer, (await peer.note(base.id))!);
      await store.applyRemote(await peer.pendingChanges());
    });
    await _waitFor(tester, find.text('View Note'));
    expect(locker.started.isCompleted, isTrue);
    expect(await tester.runAsync(store.lockRecoveries), isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(NoteEditorScreen), findsOneWidget);
    locker.release.complete();
    for (
      var frame = 0;
      frame < 10 && find.byType(NoteEditorScreen).evaluate().isNotEmpty;
      frame++
    ) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(NoteEditorScreen), findsNothing);
    final recovery = (await tester.runAsync(store.lockRecoveries))!.single;
    expect(recovery.note.lock![deviceDraftLockKey], isTrue);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a remote pin during a dirty edit preserves one note and both changes', (
    tester,
  ) async {
    final locker = NoteLocker(iterations: 1);
    addTearDown(locker.dispose);
    final (store, base) = (await tester.runAsync(() async {
      final store = await memoryStore('dirty-metadata');
      await store.setAutoSave(false);
      return (store, await store.createNote(document: noteDocumentFromLines(['Title', 'Body'])));
    }))!;
    await mountStore(tester, store, locker);
    unawaited(openNote(tester.element(find.text('All Notes')), base.id));
    await tester.pumpAndSettle();
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    await editor.apply(editor.transaction..insertText(editor.getNodeAtPath([1])!, 0, 'Draft '));
    await tester.runAsync(
      () => store.applyRemote([
        SyncRecord(
          key: SyncKey(SyncKind.note, base.id),
          updatedAt: base.updatedAt + 10,
          data: base.copyWith(pinned: true, updatedAt: base.updatedAt + 10).toJson(),
        ),
      ]),
    );
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final saved = (await tester.runAsync(store.allNotes))!.single;
    expect(saved.id, base.id);
    expect(saved.pinned, isTrue);
    expect(saved.plainText, contains('Draft Body'));
    await tester.pumpWidget(const SizedBox.shrink());
    // Drain Sembast's cooperative query yield even with no frame queued.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('a dirty locked editor survives disposal after sync removes the note', (
    tester,
  ) async {
    final originalLocker = NoteLocker(iterations: 1);
    addTearDown(originalLocker.dispose);
    final (db, store, base) = (await tester.runAsync(() async {
      final db = await newDatabaseFactoryMemory().openDatabase('durable-draft');
      addTearDown(db.close);
      final store = await NotesStore.open(db);
      await store.setAutoSave(false);
      await store.setReduceTransparency(true);
      await originalLocker.configurePassword(store, 'previous');
      final clear = await store.createNote(document: noteDocumentFromLines(['Private', 'Base']));
      return (db, store, (await originalLocker.lockNote(store, clear))!.note);
    }))!;
    await mountStore(tester, store, originalLocker);
    unawaited(openNote(tester.element(find.text('All Notes')), base.id));
    await tester.pumpAndSettle();
    final editorFinder = find.byType(AppFlowyEditor);
    await _waitFor(tester, editorFinder);
    final editor = tester.widget<AppFlowyEditor>(editorFinder).editorState;
    const draft = 'Survive editor disposal. ';
    await editor.apply(editor.transaction..insertText(editor.getNodeAtPath([1])!, 0, draft));
    await tester.pump();

    await tester.runAsync(() async {
      final rejected = (await store.pendingChanges()).singleWhere((r) => r.key.id == base.id);
      await store.applyRemote([], rejectedLocks: [rejected]);
    });
    await _waitFor(tester, find.text('View Note'));
    expect(editorFinder, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));

    await tester.runAsync(() async {
      final reopened = await NotesStore.open(db);
      expect(await reopened.note(base.id), isNull);
      final versions = await reopened.lockRecoveries();
      expect(versions, hasLength(2));
      final draftRecovery = versions.singleWhere((r) => r.note.lock!['mac'] != base.lock!['mac']);
      expect(draftRecovery.note.plainText, 'Private');
      final locker = NoteLocker(iterations: 1);
      addTearDown(locker.dispose);
      expect(await locker.validatePassword(reopened, password: 'previous'), isTrue);
      expect(await locker.recoverLockedNote(reopened, draftRecovery, 'previous'), isTrue);
      final recovered = (await reopened.allNotes()).single;
      final document = (await locker.open(
        recovered.lock!,
        (await locker.keyFor(recovered.lock!))!,
      ))!;
      expect(readNoteText(document).plainText, contains('${draft}Base'));
    });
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
