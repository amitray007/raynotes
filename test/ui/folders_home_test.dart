import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/app.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/folders_screen.dart';
import 'package:raynotes/ui/notes_screen.dart';
import 'package:raynotes/ui/widgets/inset_group.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

void main() {
  late NotesStore store;
  setUp(() async {
    final db = await newDatabaseFactoryMemory().openDatabase('home');
    store = await NotesStore.open(db);
    final parent = await store.createFolder('Work');
    final child = await store.createFolder('Project', parentId: parent.id);
    await store.createNote(folderId: child.id);
    addTearDown(db.close);
  });
  testWidgets('folder counts and nested disclosure', (tester) async {
    final locker = NoteLocker();
    addTearDown(locker.dispose);
    await tester.pumpWidget(
      AppScope(
        store: store,
        sync: SyncEngine(store),
        locker: locker,
        child: MaterialApp(
          theme: notesTheme(Brightness.light),
          builder: (context, child) =>
              lg.GlassAccessibilityScope(reduceTransparency: true, child: child!),
          home: const FoldersScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rows = tester.widgetList<ListRow>(find.byType(ListRow));
    expect(rows.map((row) => row.title), [
      'Notes',
      'Work',
      'Project',
      'Pinned',
      'Recently Deleted',
      'Settings',
      'All Notes',
    ]);
    expect(rows.firstWhere((row) => row.title == 'Project').value, '1');

    Finder folderRow(String title) =>
        find.byWidgetPredicate((widget) => widget is ListRow && widget.title == title);
    for (final name in ['Work', 'Project']) {
      expect(tester.getSize(folderRow(name)).height, 52);
    }
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Folder options'), findsNWidgets(2));
    for (final name in ['Work', 'Project']) {
      expect(tester.getSize(folderRow(name)).height, 52);
    }
    await tester.tap(find.bySemanticsLabel('Done'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Collapse Work'));
    await tester.pumpAndSettle();
    expect(find.text('Project').hitTestable(), findsNothing);
    // The home screen has no collapsible "All Folders" header.
    expect(find.text('All Folders'), findsNothing);
    expect(find.byTooltip('Expand Work'), findsOneWidget);
    expect(find.text('Project').hitTestable(), findsNothing);
    await tester.tap(find.byTooltip('Expand Work'));
    await tester.pumpAndSettle();
    expect(find.text('Project').hitTestable(), findsOneWidget);
    await tester.drag(find.text('Project'), const Offset(-320, 0));
    await tester.pumpAndSettle();
    expect(find.text('Move').hitTestable(), findsOneWidget);
    expect(find.text('Delete').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    expect(find.text('Move Folder'), findsOneWidget);
    expect(find.text('All Folders').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('touch and mouse holds open folder actions and Back closes one layer', (
    tester,
  ) async {
    final locker = NoteLocker();
    final sync = SyncEngine(store);
    addTearDown(locker.dispose);
    addTearDown(sync.dispose);
    await tester.pumpWidget(
      AppScope(
        store: store,
        sync: sync,
        locker: locker,
        child: MaterialApp(
          theme: notesTheme(Brightness.light),
          builder: (context, child) =>
              lg.GlassAccessibilityScope(reduceTransparency: true, child: child!),
          home: const FoldersScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> hold(String name, PointerDeviceKind kind) async {
      final row = find.ancestor(of: find.text(name), matching: find.byType(ListRow)).first;
      final pressed = NotesColors.of(tester.element(row)).cellPressed;
      final gesture = await tester.startGesture(tester.getCenter(find.text(name)), kind: kind);
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox && widget.decoration == BoxDecoration(color: pressed),
          ),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 164));
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await tester.pumpAndSettle();
    }

    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
      await hold('Notes', kind);
      expect(find.text('New Note').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('New Note'), findsNothing);
      expect(find.text('All Notes').hitTestable(), findsOneWidget);
    }

    await hold('Project', PointerDeviceKind.mouse);
    await tester.tap(find.text('Edit Folder').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Edit Folder').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Edit Folder'), findsNothing);
    expect(find.text('All Notes').hitTestable(), findsOneWidget);

    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    expect(find.byType(NotesScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a long tag list stops at three rows until Show All', (tester) async {
    await tester.runAsync(() async {
      for (var i = 0; i < 30; i++) {
        await store.createNote(
          document: {
            'document': {
              'type': 'page',
              'children': [
                {
                  'type': 'paragraph',
                  'data': {
                    'delta': [
                      {'insert': '#topic$i'},
                    ],
                  },
                },
              ],
            },
          },
        );
      }
    });
    final locker = NoteLocker();
    addTearDown(locker.dispose);
    await tester.pumpWidget(
      AppScope(
        store: store,
        sync: SyncEngine(store),
        locker: locker,
        child: MaterialApp(
          theme: notesTheme(Brightness.light),
          builder: (context, child) =>
              lg.GlassAccessibilityScope(reduceTransparency: true, child: child!),
          home: const FoldersScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chips = find.textContaining('#topic');
    final rows = {
      for (final chip in chips.evaluate()) tester.getTopLeft(find.byWidget(chip.widget)).dy,
    };
    expect(chips.evaluate().length, lessThan(30));
    expect(rows.length, lessThanOrEqualTo(3));
    expect(find.text('Show All'), findsOneWidget);

    await tester.dragUntilVisible(
      find.text('Show All'),
      find.byType(Scrollable).first,
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show All'));
    await tester.pumpAndSettle();
    expect(find.textContaining('#topic'), findsNWidgets(30));
    expect(find.text('Show Less'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
