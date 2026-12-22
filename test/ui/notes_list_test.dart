import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:appflowy_editor/appflowy_editor.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Slider;
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/app.dart';
import 'package:raynotes/data/models.dart' show NoteFont, NoteTextSize;
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/data/sync_record.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_commands.dart' show monostyledKey;
import 'package:raynotes/ui/editor/media_block.dart' show NotePhoto;
import 'package:raynotes/ui/editor/note_editor_screen.dart';
import 'package:raynotes/ui/note_sharing.dart';
import 'package:raynotes/ui/search_screen.dart';
import 'package:raynotes/ui/widgets/glass.dart';
import 'package:raynotes/ui/widgets/note_row.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

Finder _icon(String label) =>
    find.byWidgetPredicate((widget) => widget is GlassIconButton && widget.label == label);

Future<NotesStore> _launch(WidgetTester tester, {bool configurePassword = true}) async {
  final (db, store) = (await tester.runAsync(() async {
    final db = await newDatabaseFactoryMemory().openDatabase('list.db');
    final store = await NotesStore.open(db);
    await store.setReduceTransparency(true);
    await store.createNote(document: noteDocumentFromLines(['Trip Photos', 'Pack bags #travel']));
    await store.createNote(document: noteDocumentFromLines(['Trip Budget', 'Book the hotel']));
    await store.createNote(document: noteDocumentFromLines(['Groceries', 'Get milk']));
    return (db, store);
  }))!;
  // A configured notes password, as Settings > Note Lock leaves it.
  final locker = NoteLocker(iterations: 1);
  if (configurePassword) {
    await tester.runAsync(() => locker.configurePassword(store, 'test-notes-password'));
  }
  final sync = SyncEngine(store);
  addTearDown(() async {
    sync.dispose();
    locker.dispose();
    await db.close();
  });
  await tester.pumpWidget(RaynotesApp(store: store, sync: sync, locker: locker));
  await tester.pumpAndSettle();
  return store;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _waitForStoreUpdate(WidgetTester tester, Finder finder) async {
  // The write can finish while Sembast's query notification is on a real timer.
  final wait = Stopwatch()..start();
  await tester.pump();
  while (finder.evaluate().isEmpty && wait.elapsed < const Duration(seconds: 2)) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  expect(finder, findsOneWidget);
}

void main() {
  testWidgets('a held note highlights and swaps titles without overlap through lift and Back', (
    tester,
  ) async {
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    final title = find.text('Trip Budget');
    final row = find.ancestor(of: title, matching: find.byType(NoteRow));
    final color = NotesColors.of(tester.element(row));
    final pressedFill = find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox && widget.decoration == BoxDecoration(color: color.cellPressed),
      ),
    );
    Iterable<TextStyle?> titleStyles() => tester
        .widgetList<RichText>(
          find.byWidgetPredicate(
            (widget) => widget is RichText && widget.text.toPlainText() == 'Trip Budget',
          ),
        )
        .map((text) => text.text.style);

    final resting = titleStyles().single;
    final gesture = await tester.startGesture(tester.getCenter(title));
    await tester.pump(const Duration(milliseconds: 16));
    expect(pressedFill, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 104));
    expect(pressedFill, findsOneWidget);
    // Like iOS, the menu lifts and opens while the finger is still down.
    for (var frame = 0; frame < 32; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      final shownTitles = title.evaluate().where(
        (element) => find
            .ancestor(
              of: find.byElementPredicate((candidate) => candidate == element),
              matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0),
            )
            .evaluate()
            .isEmpty,
      );
      expect(shownTitles.length, lessThanOrEqualTo(1));
    }
    await tester.pumpAndSettle();
    expect(find.text('Pin Note'), findsOneWidget);
    await gesture.up(timeStamp: const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.text('Pin Note'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    for (var frame = 0; frame < 28; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      // Always exactly one overlay title. The source row stays hidden.
      expect(titleStyles().length, lessThanOrEqualTo(2));
    }
    await tester.pumpAndSettle();
    expect(find.text('Pin Note'), findsNothing);
    expect(title.hitTestable(), findsOneWidget);
    expect(titleStyles(), [resting]);
  });

  testWidgets('a delayed 20 ms tap opens the note without showing its context menu', (
    tester,
  ) async {
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    final position = tester.getCenter(find.text('Trip Budget'));
    final gesture = await tester.createGesture(pointer: 41);
    await gesture.down(position);
    // A stalled frame: the release is already queued when the lift deadline
    // fires (this timer is due with it but runs right after it).
    Timer(const Duration(milliseconds: 180), () {
      tester.binding.handlePointerEvent(
        PointerUpEvent(
          pointer: 41,
          position: position,
          timeStamp: const Duration(milliseconds: 20),
        ),
      );
    });
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditorScreen), findsOneWidget);
    expect(find.text('Pin Note'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('a slow tap shorter than the hold opens the note, not its menu', (tester) async {
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    final gesture = await tester.startGesture(tester.getCenter(find.text('Trip Budget')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Pin Note'), findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditorScreen), findsOneWidget);
    expect(find.text('Pin Note'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('the entrance paints the same document blocks that remain after the slide', (
    tester,
  ) async {
    final store = await _launch(tester);
    const pixel =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jOioAAAAASUVORK5CYII=';
    const labels = [
      'Styled note',
      'Quote text',
      'Checklist text',
      'Code text',
      'Table text',
      'After photo',
    ];
    final document = Document(
      root: pageNode(
        children: [
          headingNode(level: 1, text: labels[0]),
          quoteNode(delta: Delta()..insert(labels[1])),
          todoListNode(checked: true, text: labels[2]),
          paragraphNode(text: labels[3], attributes: {monostyledKey: true}),
          TableNode.fromList([
            [labels[4]],
          ]).node,
          imageNode(url: pixel, width: 48, height: 48),
          paragraphNode(text: labels[5]),
        ],
      ),
    );
    await tester.runAsync(() => store.createNote(document: document.toJson()));
    await _tap(tester, find.text('All Notes'));
    await tester.tap(find.text(labels.first));
    await tester.pump();
    final editor = find.byType(AppFlowyEditor);
    for (var i = 0; i < 8 && editor.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 16));
    final state = tester.state(editor);
    final route = ModalRoute.of(tester.element(editor))!;
    expect(route.animation!.status, AnimationStatus.forward);

    Finder rich(String label) => find.descendant(
      of: editor,
      matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == label),
    );
    TextStyle? style(String label) {
      final span = tester.widget<RichText>(rich(label)).text;
      return span.getSpanForPosition(const TextPosition(offset: 0))?.style ?? span.style;
    }

    List<Rect> geometry() {
      final origin = tester.getTopLeft(editor);
      return [
        for (final block in [...labels.map(rich), find.byType(NotePhoto)])
          tester.getRect(block).shift(-origin),
      ];
    }

    expect(style(labels[1])?.color, NotesColors.light.secondaryLabel);
    expect(style(labels[3])?.fontFamily, 'monospace');
    final during = geometry();
    await tester.pumpAndSettle();
    expect(tester.state(editor), same(state));
    final after = geometry();
    for (var i = 0; i < during.length; i++) {
      expect((after[i].topLeft - during[i].topLeft).distance, lessThan(0.01));
      expect(after[i].width, closeTo(during[i].width, 0.01));
      expect(after[i].height, closeTo(during[i].height, 0.01));
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('format segments apply a heading and show selection', (tester) async {
    final store = await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Trip Budget'));
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    editor.selection = Selection.collapsed(Position(path: [1]));
    await tester.pumpAndSettle();
    await _tap(tester, find.bySemanticsLabel(RegExp(r'^Format')));
    await _tap(tester, find.text('Heading'));
    final node = editor.getNodeAtPath([1])!;
    expect(node.type, HeadingBlockKeys.type);
    expect(node.attributes[HeadingBlockKeys.level], 2);
    expect(
      find.ancestor(
        of: find.text('Heading'),
        matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.selected == true),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.runAsync(store.allNotes);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('one tap on editor Move Note opens the folder sheet', (tester) async {
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Trip Budget'));
    await _tap(tester, find.bySemanticsLabel('More').hitTestable());
    await _tap(tester, find.text('Move Note'));
    expect(find.text('Move to Folder'), findsOneWidget);
    raynotesNavigator!.pop();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('editor Note Options opens the font preview and keeps changes on this note', (
    tester,
  ) async {
    final store = await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Trip Photos'));
    await _tap(tester, find.byWidgetPredicate((w) => w is BarIcon && w.label == 'More'));
    await _tap(tester, find.text('Note Options'));
    await _tap(tester, find.text('Font & Size'));
    expect(find.text('Your notes will look like this'), findsOneWidget);
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChangeEnd!(NoteTextSize.large.index.toDouble());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Font'));
    await _tap(tester, find.text('Serif'));
    await _tap(tester, _icon('Back'));
    final notes = (await tester.runAsync(() => store.watchNotes().first))!;
    final note = notes.firstWhere((note) => note.title == 'Trip Photos');
    final other = notes.firstWhere((note) => note.title == 'Trip Budget');
    expect((note.font, note.textSize), (NoteFont.serif, NoteTextSize.large));
    expect((other.font, other.textSize), (NoteFont.inter, NoteTextSize.standard));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  });

  testWidgets('Page Cover and first-time Lock open sheets from the editor', (tester) async {
    await _launch(tester, configurePassword: false);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Trip Photos'));
    final more = find.byWidgetPredicate((w) => w is BarIcon && w.label == 'More');
    await _tap(tester, more);
    await _tap(tester, find.text('Note Options'));
    await _tap(tester, find.text('Page Cover'));
    expect(find.text('Choose from Gallery'), findsOneWidget);
    expect(find.text('Image Link'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Page Cover')).dy, greaterThan(300));
    await _tap(tester, _icon('Close'));

    await _tap(tester, more);
    await _tap(tester, find.text('Lock'));
    expect(find.text('Note Lock'), findsOneWidget);
    expect(find.text('Create Password'), findsOneWidget);
    expect(find.text('Set Password'), findsNothing);
    await _tap(tester, _icon('Close'));
    expect(find.byType(NoteEditorScreen), findsOneWidget);
  });

  testWidgets('a rejected locked note leaves a notice that opens recovery', (tester) async {
    Future<void> waitFor(Finder finder) async {
      // Store streams and key derivation finish on real async time.
      for (var frame = 0; frame < 100 && finder.evaluate().isEmpty; frame++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(finder, findsOneWidget);
    }

    final store = await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    final recovery = find.text('Recover Locked Notes');
    expect(recovery, findsNothing);
    final scope = AppScope.of(tester.element(find.text('Trip Photos')));
    await tester.runAsync(() async {
      final note = (await store.allNotes()).singleWhere((n) => n.title == 'Trip Photos');
      expect(await scope.locker.lockNote(store, note), isNotNull);
      final rejected = (await store.pendingChanges()).singleWhere((r) => r.key.id == note.id);
      await store.applyRemote([], rejectedLocks: [rejected]);
      expect(await store.lockRecoveries(), hasLength(1));
    });
    await waitFor(recovery);
    expect(find.text('Trip Photos'), findsNothing);
    await _tap(tester, recovery);
    await waitFor(find.text('Trip Photos'));
    await _tap(tester, find.text('Trip Photos'));
    await waitFor(find.text('Locked Note Recovered'));
    expect(find.text('Previous Password'), findsNothing);
    expect((await tester.runAsync(store.lockRecoveries))!, isEmpty);
    expect(find.text('Trip Photos'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('sync removal keeps a held Move gesture from moving all notes', (tester) async {
    final store = await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, _icon('More'));
    await _tap(tester, find.text('Select Notes'));
    expect(find.text('Move All'), findsOneWidget);
    await _tap(tester, find.text('Trip Photos'));
    final move = find.text('Move');
    final position = tester.getCenter(move);
    final gesture = await tester.startGesture(position);
    await tester.pump();

    await tester.runAsync(() async {
      final note = (await store.allNotes()).singleWhere((n) => n.title == 'Trip Photos');
      final stamp = note.updatedAt + 1;
      final trashed = note.copyWith(deletedAt: () => stamp, updatedAt: stamp);
      await store.applyRemote([
        SyncRecord(key: SyncKey(SyncKind.note, note.id), updatedAt: stamp, data: trashed.toJson()),
      ]);
    });
    // The store's change stream delivers on real async time, not fake time.
    for (var i = 0; i < 50 && find.text('1 Selected').evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Move All'), findsNothing);
    expect(find.text('1 Selected'), findsNothing);
    await gesture.up();
    await tester.tapAt(position);
    await tester.pumpAndSettle();
    expect(find.text('Move to Folder'), findsNothing);
    await _tap(tester, find.text('Trip Budget'));
    await _tap(tester, move);
    expect(find.text('Move to Folder'), findsOneWidget);
    raynotesNavigator!.pop();
    await tester.pumpAndSettle();
    await _tap(tester, _icon('Done'));
  });

  testWidgets('search opens in place, follows the keyboard, and updates its headers', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Search').hitTestable());
    final search = find.byType(SearchScreen);
    final cards = find.descendant(of: search, matching: find.byType(NoteRow));
    expect(search, findsOneWidget);
    expect(find.text('Recent Notes'), findsOneWidget);
    expect(cards, findsNWidgets(3));
    // Search results name their folder: three lines.
    expect(tester.getSize(cards.first).height, 84);

    final close = _icon('Close Search');
    expect(tester.getSize(close), const Size.square(48));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(close).dy, closeTo(844 - 320 - 8, 0.01));

    final field = find.descendant(of: search, matching: find.byType(CupertinoTextField));
    final semantics = tester.ensureSemantics();
    try {
      final editable = find.descendant(of: field, matching: find.byType(EditableText));
      expect(tester.getSemantics(editable).flagsCollection.isEnabled, Tristate.isTrue);
      final focus = tester.widget<CupertinoTextField>(field).focusNode!;
      focus.unfocus();
      await tester.pump();
      await tester.tap(editable);
      await tester.pump();
      expect(focus.hasFocus, isTrue);
    } finally {
      semantics.dispose();
    }
    await tester.enterText(field, 'Trip');
    await tester.pump();
    expect(find.text('Notes'), findsWidgets);
    expect(find.text('2 Found'), findsOneWidget);
    expect(cards, findsNWidgets(2));

    await tester.enterText(field, '#trav');
    await tester.pump();
    expect(find.text('1 Found'), findsOneWidget);
    expect(tester.widget<NoteRow>(cards).note.title, 'Trip Photos');

    await tester.enterText(field, 'zzzz');
    await tester.pump();
    expect(find.text('No result found'), findsOneWidget);
    expect(cards, findsNothing);

    await _tap(tester, close);
    expect(find.byType(SearchScreen), findsNothing);
    expect(find.text('All Notes'), findsWidgets);
  });

  testWidgets('search matches case and tag prefixes and respects accents, locks and trash', (
    tester,
  ) async {
    final store = await _launch(tester);
    final note = (await tester.runAsync(
      () => store.createNote(document: noteDocumentFromLines(['Café', 'Private code #secret'])),
    ))!;
    await _tap(tester, find.text('Search').hitTestable());
    final search = find.byType(SearchScreen);
    final field = find.descendant(of: search, matching: find.byType(CupertinoTextField));
    final results = find.descendant(of: search, matching: find.byType(NoteRow));
    Future<void> query(String value, {required bool found}) async {
      await tester.enterText(field, value);
      await tester.pump();
      if (found) {
        expect(tester.widget<NoteRow>(results).note.id, note.id);
      } else {
        expect(results, findsNothing);
        expect(find.text('No result found'), findsOneWidget);
      }
    }

    await query(' CAFÉ ', found: true);
    await query('cafe', found: false);
    await query('#SECR', found: true);
    await query('PRIVATE', found: true);
    await query('PRIVATE CODE', found: true);

    final locker = AppScope.of(tester.element(search)).locker;
    final locked = await tester.runAsync(() => locker.lockNote(store, note, edited: false));
    expect(locked, isNotNull);
    final noResults = find.text('No result found');
    await _waitForStoreUpdate(tester, noResults);
    expect(results, findsNothing);
    await query('#secr', found: false);
    await query('café', found: true);

    await tester.runAsync(() => store.trashNote(note.id));
    await _waitForStoreUpdate(tester, noResults);
    expect(results, findsNothing);
  });

  testWidgets('search applies the latest broad query and can narrow its results', (tester) async {
    final store = await _launch(tester);
    await tester.runAsync(() async {
      for (var index = 0; index < 40; index++) {
        await store.createNote(document: noteDocumentFromLines(['Field report $index', '#field']));
      }
    });
    await _tap(tester, find.text('Search').hitTestable());
    final search = find.byType(SearchScreen);
    final field = find.descendant(of: search, matching: find.byType(CupertinoTextField));

    await tester.enterText(field, 'unmatched');
    await tester.enterText(field, 'Field report');
    await tester.pumpAndSettle();
    await _waitForStoreUpdate(tester, find.text('40 Found'));
    expect(find.text('No result found'), findsNothing);

    await tester.enterText(field, 'Field report 39');
    await tester.pumpAndSettle();
    expect(find.text('1 Found'), findsOneWidget);
    final row = find.descendant(of: search, matching: find.byType(NoteRow));
    expect(tester.widget<NoteRow>(row).note.title, 'Field report 39');

    await tester.enterText(field, '#fie');
    await tester.pumpAndSettle();
    expect(find.text('40 Found'), findsOneWidget);

    await tester.enterText(field, 'unmatched');
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(find.text('Recent Notes'), findsOneWidget);
    expect(find.text('No result found'), findsNothing);
  });

  testWidgets('a search result opens the editor and Back returns to the original list', (
    tester,
  ) async {
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Search').hitTestable());
    final search = find.byType(SearchScreen);
    final field = find.descendant(of: search, matching: find.byType(CupertinoTextField));
    await tester.enterText(field, 'Trip Budget');
    await tester.pump();
    final result = find.descendant(of: search, matching: find.byType(NoteRow));
    await tester.tap(result);
    await tester.pump();
    expect(find.byType(NoteEditorScreen), findsOneWidget);
    await tester.pumpAndSettle();
    expect(search, findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('All Notes'), findsWidgets);
    expect(find.text('Search').hitTestable(), findsOneWidget);
    expect(search, findsNothing);
  });

  testWidgets('a held note can slide to Move and to Delete in its menu', (tester) async {
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    Future<void> slideTo(String action) async {
      final hold = await tester.startGesture(tester.getCenter(find.text('Trip Budget')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 600));
      await hold.moveTo(tester.getCenter(find.text(action)));
      await tester.pump();
      await hold.up();
      await tester.pumpAndSettle();
    }

    await slideTo('Move');
    expect(find.text('Move to Folder'), findsOneWidget);
    await _tap(tester, _icon('Close'));
    await slideTo('Delete');
    for (var i = 0; i < 40 && find.text('Trip Budget').evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pumpAndSettle();
    }
    expect(find.text('Trip Budget'), findsNothing);
    expect(find.text('Trip Photos').hitTestable(), findsOneWidget);
  });

  testWidgets('a tap between the menu buttons and the next action runs nothing', (tester) async {
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await tester.longPress(find.text('Trip Budget'));
    await tester.pumpAndSettle();
    final divider = tester.getCenter(find.byType(lg.GlassMenuDivider).hitTestable());
    await tester.tapAt(Offset(tester.getCenter(find.text('Delete')).dx, divider.dy));
    await tester.pumpAndSettle();
    expect(find.text('Pin Note').hitTestable(), findsOneWidget);
  });

  testWidgets('a held note that leaves the list does not break the lift', (tester) async {
    final store = await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    final hold = await tester.startGesture(tester.getCenter(find.text('Trip Budget')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() async {
      final note = (await store.allNotes()).singleWhere((note) => note.title == 'Trip Budget');
      await store.trashNote(note.id);
    });
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(NoteRow), findsNWidgets(2));
    await hold.moveBy(const Offset(4, 4));
    await hold.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  });

  testWidgets('Back ends note selection and folder editing before it leaves', (tester) async {
    await _launch(tester);
    await _tap(tester, find.text('Edit'));
    expect(find.text('Edit'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Edit'), findsOneWidget);

    await _tap(tester, find.text('All Notes'));
    await _tap(tester, _icon('More'));
    await _tap(tester, find.text('Select Notes'));
    await _tap(tester, find.text('Trip Photos'));
    expect(find.text('1 Selected'), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('1 Selected'), findsNothing);
    expect(find.text('Trip Photos').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Edit').hitTestable(), findsOneWidget);
  });

  testWidgets('deleting an open note returns to its list', (tester) async {
    await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Trip Photos'));
    final more = find.byWidgetPredicate(
      (widget) => widget is BarIcon && widget.label == 'More' && widget.onPressed != null,
    );
    await _waitForStoreUpdate(tester, more);
    await tester.pumpAndSettle();
    await _tap(tester, more);
    await tester.tap(find.text('Delete').hitTestable());
    // The delete and the store's notice of it arrive on separate frames.
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(NoteEditorScreen), findsNothing);
    expect(find.text('Trip Budget').hitTestable(), findsOneWidget);
    expect(find.text('Trip Photos'), findsNothing);
  });

  testWidgets('selection offers export and lock for only the selected notes', (tester) async {
    final store = await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, _icon('More'));
    expect(find.text('Import Markdown…'), findsNothing);
    await _tap(tester, find.text('Select Notes'));
    await _tap(tester, _icon('More'));
    expect(find.text('Export'), findsOneWidget);
    expect(find.text('Lock'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Trip Photos'));
    await _tap(tester, find.text('Trip Budget'));
    expect(find.text('2 Selected'), findsWidgets);
    expect(tester.widget<GlassIconButton>(_icon('Done')).icon, CupertinoIcons.checkmark);
    expect(find.text('Move'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);

    await _tap(tester, _icon('More'));
    await _tap(tester, find.text('Export'));
    expect(find.text('Export As'), findsOneWidget);
    expect(find.text('Markdown'), findsOneWidget);
    expect(find.text('Text'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('2 Selected'), findsWidgets);

    await _tap(tester, _icon('More'));
    await _tap(tester, find.text('Lock'));
    final notes = (await tester.runAsync(() => store.watchNotes().first))!;
    expect(
      notes.where((note) => note.locked).map((note) => note.title),
      unorderedEquals(['Trip Photos', 'Trip Budget']),
    );
    expect(find.text('2 Selected'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('bulk move opens the folder tree and moves both notes into a subfolder', (
    tester,
  ) async {
    final store = await _launch(tester);
    final child = await tester.runAsync(() async {
      final parent = await store.createFolder('Trips');
      return store.createFolder('Summer', parentId: parent.id);
    });
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, _icon('More'));
    await _tap(tester, find.text('Select Notes'));
    await _tap(tester, find.text('Trip Photos'));
    await _tap(tester, find.text('Trip Budget'));
    await _tap(tester, find.text('Move'));
    expect(find.text('Move to Folder'), findsOneWidget);
    expect(find.text('New Folder'), findsOneWidget);
    await _tap(tester, find.text('All Folders').hitTestable());
    expect(find.text('Summer'), findsNothing);
    await _tap(tester, find.text('All Folders').hitTestable());
    await _tap(tester, find.text('Summer').hitTestable());
    final moved = (await tester.runAsync(() => store.watchNotes(folderId: child!.id).first))!;
    expect(moved.map((note) => note.title), unorderedEquals(['Trip Photos', 'Trip Budget']));
  });

  testWidgets('Move All and confirmed Delete All target only pinned notes', (tester) async {
    final store = await _launch(tester);
    final (pinned, folder) = (await tester.runAsync(() async {
      final notes = await store.watchNotes().first;
      final pinned = notes.where((note) => note.title.startsWith('Trip')).toList();
      for (final note in pinned) {
        await store.setPinned(note.id, true);
      }
      return (pinned, await store.createFolder('Destination'));
    }))!;
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Pinned').first);
    Future<void> select() async {
      await _tap(tester, _icon('More'));
      await _tap(tester, find.text('Select Notes'));
    }

    await select();
    await _tap(tester, find.text('Move All'));
    await _tap(tester, find.text('Destination').hitTestable());
    final moved = (await tester.runAsync(() => store.watchNotes(folderId: folder.id).first))!;
    expect(moved.map((n) => n.id), unorderedEquals(pinned.map((n) => n.id)));
    await select();
    await _tap(tester, find.text('Delete All'));
    expect(find.text('Move 2 Notes to Recently Deleted?'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect((await tester.runAsync(() => store.watchNotes().first))!, hasLength(3));
    await _tap(tester, find.text('Delete All'));
    await _tap(tester, find.text('Delete All').hitTestable().last);
    expect((await tester.runAsync(() => store.watchNotes().first))!.single.title, 'Groceries');
  });

  testWidgets('auto save off keeps edits until the editor closes', (tester) async {
    final store = await _launch(tester);
    final note = (await tester.runAsync(() async {
      await store.setAutoSave(false);
      return (await store.watchNotes().first).firstWhere((n) => n.title == 'Trip Photos');
    }))!;
    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Trip Photos'));
    // The document snapshot is read after the last frame of the slide.
    await tester.pump(const Duration(milliseconds: 16));
    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    await editor.apply(editor.transaction..insertText(editor.getNodeAtPath([1])!, 0, 'Draft '));
    await tester.pump(const Duration(seconds: 1));
    expect((await tester.runAsync(() => store.note(note.id)))!.plainText, isNot(contains('Draft')));
    await _tap(tester, _icon('Back').hitTestable());
    expect(find.byType(AppFlowyEditor), findsNothing);
    expect(
      (await tester.runAsync(() => store.note(note.id)))!.plainText,
      contains('Draft Pack bags'),
    );
  });

  test('exports the selected notes as one file in each format', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('export.db');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    final photos = await store.createNote(
      document: noteDocumentFromLines(['Trip Photos', 'Pack bags']),
    );
    final budget = await store.createNote(
      document: noteDocumentFromLines(['Trip Budget', 'Book hotel']),
    );
    await store.createNote(document: noteDocumentFromLines(['Groceries']));

    final file = await buildNotesExport([photos, budget], ShareFormat.markdown);
    expect(file.name, 'Selected Notes.md');
    expect(file.mimeType, 'text/markdown');
    final text = utf8.decode(file.bytes);
    expect(text, contains('Trip Photos'));
    expect(text, contains('Trip Budget'));
    expect(text, isNot(contains('Groceries')));

    final plain = await buildNotesExport([photos, budget], ShareFormat.text);
    expect(plain.name, 'Selected Notes.txt');
    expect(utf8.decode(plain.bytes), 'Trip Photos\nPack bags\n\nTrip Budget\nBook hotel');

    final pdf = await buildNotesExport([photos, budget], ShareFormat.pdf);
    expect(pdf.name, 'Selected Notes.pdf');
    expect(ascii.decode(pdf.bytes.take(4).toList()), '%PDF');
  });

  testWidgets('an edit keeps the other row widgets in place', (tester) async {
    const editedTitle = 'Edited Photos';
    final store = await _launch(tester);
    await _tap(tester, find.text('All Notes'));
    final before = {
      for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow))) row.note.title: row,
    };
    final updated = await tester.runAsync(
      () => store.updateDocument(
        before['Trip Photos']!.note.id,
        noteDocumentFromLines([editedTitle, 'Pack bags #travel']),
      ),
    );
    expect(updated?.title, editedTitle);

    await _waitForStoreUpdate(tester, find.text(editedTitle));

    final after = {
      for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow))) row.note.title: row,
    };
    expect(after['Trip Budget'], same(before['Trip Budget']));
    expect(after['Groceries'], same(before['Groceries']));
  });

  testWidgets('a deleted folder opens read-only and Delete Now needs confirmation', (tester) async {
    final store = await _launch(tester);
    final folder = (await tester.runAsync(() async {
      final folder = await store.createFolder('Drafts');
      await store.createNote(folderId: folder.id, document: noteDocumentFromLines(['First draft']));
      await store.removeFolder(folder.id);
      return folder;
    }))!;
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Recently Deleted').first);
    expect(find.text('First draft'), findsNothing);
    await _tap(tester, find.text('Drafts').hitTestable());
    final row = tester.widget<NoteRow>(find.byType(NoteRow));
    expect(row.note.title, 'First draft');
    expect(row.onTap, isNull);
    expect(row.trailingActions, isEmpty);
    await _tap(tester, _icon('More'));
    await _tap(tester, find.text('Delete Now'));
    await _tap(tester, find.text('Cancel'));
    expect((await tester.runAsync(() => store.folder(folder.id)))!.inTrash, isTrue);
    await _tap(tester, _icon('More'));
    await _tap(tester, find.text('Delete Now'));
    await _tap(tester, find.text('Delete Now').hitTestable());
    expect((await tester.runAsync(() => store.folder(folder.id)))!.removed, isTrue);
    expect(find.text('Drafts').hitTestable(), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('empty Recently Deleted shows retention, search and compose', (tester) async {
    await _launch(tester);
    await _tap(tester, find.text('Recently Deleted').first);
    expect(find.text('No Notes'), findsWidgets);
    expect(find.textContaining('after 30 days'), findsOneWidget);
    expect(find.text('Search').hitTestable(), findsOneWidget);
    expect(_icon('New Note').hitTestable(), findsOneWidget);
  });
}
