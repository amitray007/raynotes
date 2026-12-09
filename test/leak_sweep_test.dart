import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leak_tracker_flutter_testing/leak_tracker_flutter_testing.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/local_backups.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  LeakTesting.enable();

  late NotesStore store;
  setUp(() async {
    store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('leak-sweep'));
    addTearDown(store.close);
  });

  testWidgets('app, notes list and editor dispose their owned objects', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 900);
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({});

    await tester.runAsync(() async {
      await store.setReduceTransparency(true);
      await store.setAutoSave(false);
      final folder = await store.createFolder('Sweep Folder');
      await store.createNote(
        folderId: folder.id,
        document: noteDocumentFromLines(['Sweep Note', 'Sweep body']),
      );
    });
    final sync = SyncEngine(store);
    final locker = NoteLocker(iterations: 1);
    addTearDown(sync.dispose);
    addTearDown(locker.dispose);

    await tester.pumpWidget(
      RaynotesApp(store: store, sync: sync, locker: locker, initialAppLock: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sweep Folder').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sweep Note').hitTestable());
    await tester.pumpAndSettle();
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(editor.isDisposed, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  testWidgets('store close releases the active automatic backup scheduler', (tester) async {
    // Install the timer while the app is inactive so the test needs no filesystem.
    final binding = tester.binding;
    final previousState = binding.lifecycleState ?? AppLifecycleState.resumed;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() => binding.handleAppLifecycleStateChanged(previousState));
    await tester.runAsync(() => store.setBackupSchedule(BackupSchedule.daily));
    final backups = localBackups(store);
    backups.startAutomatic();
    await tester.pump();

    var revisions = 0;
    backups.revision.addListener(() => revisions++);
    await tester.runAsync(backups.useAppFolder);
    expect(revisions, 1);
    await tester.runAsync(store.close);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 15));
    expect(revisions, 1);
  });

  testWidgets('sync can finish a pending start and run after disposal', (tester) async {
    late SyncEngine runningSync;
    var updates = 0;
    await tester.runAsync(() async {
      final startingSync = SyncEngine(store);
      final starting = startingSync.start();
      startingSync.dispose();
      await starting;

      final purgeStarted = Completer<void>();
      final finishPurge = Completer<void>();
      runningSync = SyncEngine(
        store,
        purgeExpiredTrash: () {
          purgeStarted.complete();
          return finishPurge.future;
        },
      );
      addTearDown(runningSync.dispose);
      runningSync.status.addListener(() => updates++);
      final running = runningSync.start();
      await purgeStarted.future;
      final updatesBeforeDisposal = updates;
      runningSync.dispose();
      finishPurge.complete();
      await running;
      expect(updatesBeforeDisposal, 1);
    });
    runningSync.noteLocalChange();
    await runningSync.start();
    expect(updates, 1);
  });
}
