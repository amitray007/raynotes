import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/app.dart';
import 'package:raynotes/data/backup.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/l10n/delegates.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/backup_actions.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

void main() {
  testWidgets('a wrong backup password offers the notes that are not locked', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final factory = newDatabaseFactoryMemory();
    final (store, locker, archive) = (await tester.runAsync(() async {
      final source = await NotesStore.open(await factory.openDatabase('source'));
      final sourceLocker = NoteLocker(iterations: 1);
      await sourceLocker.configurePassword(source, 'forgotten');
      await source.createNote(document: noteDocumentFromLines(['Open note']));
      final locked = await source.createNote(document: noteDocumentFromLines(['Secret']));
      await sourceLocker.lockNote(source, locked);
      final archive = await createBackup(source, now: DateTime(2026, 12, 7));
      sourceLocker.dispose();

      final target = await NotesStore.open(await factory.openDatabase('target'));
      final locker = NoteLocker(iterations: 1);
      await locker.configurePassword(target, 'current');
      return (target, locker, archive);
    }))!;
    addTearDown(locker.dispose);
    final directory = Directory.systemTemp.createTempSync('raynotes-restore-ui-');
    addTearDown(() => directory.deleteSync(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (_) async => directory.path,
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));

    final sync = SyncEngine(store);
    addTearDown(sync.dispose);
    await tester.pumpWidget(
      AppScope(
        store: store,
        sync: sync,
        locker: locker,
        child: MaterialApp(
          theme: notesTheme(Brightness.light),
          localizationsDelegates: localizationsDelegates,
          builder: (_, child) =>
              lg.GlassAccessibilityScope(reduceTransparency: true, child: child!),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => restoreBackupFrom(
                context,
                title: 'Restore?',
                open: () => Stream.value(utf8.encode(archive)),
              ),
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );

    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    await waitFor(find.text('Merge'));
    await tester.tap(find.text('Merge'));
    for (var attempt = 0; attempt < 2; attempt++) {
      await waitFor(find.byType(EditableText));
      await tester.enterText(find.byType(EditableText), 'guess');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore'));
      await waitFor(find.text('Wrong Password'));
      expect(find.text('Skip Locked Notes'), findsOneWidget);
      if (attempt == 0) await tester.tap(find.text('Try Again'));
    }
    await tester.tap(find.text('Skip Locked Notes'));
    await waitFor(find.text('Backup Restored'));
    final notes = (await tester.runAsync(store.allNotes))!;
    expect(notes.map((note) => note.title), ['Open note']);
    expect(directory.listSync(), isEmpty);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());
  });
}
