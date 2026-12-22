import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/l10n/delegates.dart';
import 'package:raynotes/l10n/strings.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/edit_menu.dart';
import 'package:raynotes/ui/editor/note_clipboard.dart';

String? _clipboard;

EditorState _editor(List<Node> nodes) =>
    EditorState(document: Document.blank()..insert([0], nodes));

Selection _range(int startLine, int start, int endLine, int end) => Selection(
  start: Position(path: [startLine], offset: start),
  end: Position(path: [endLine], offset: end),
);

Selection _caret(int line, int offset) =>
    Selection.collapsed(Position(path: [line], offset: offset));

List<String> _lines(EditorState editor) => [
  for (final node in editor.document.root.children) node.delta?.toPlainText() ?? node.type,
];

List<String> _types(EditorState editor) => [
  for (final node in editor.document.root.children) node.type,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        switch (call.method) {
          case 'Clipboard.setData':
            _clipboard = (call.arguments as Map)['text'] as String?;
          case 'Clipboard.getData':
            return _clipboard == null ? null : {'text': _clipboard};
          case 'Clipboard.hasStrings':
            return {'value': _clipboard?.isNotEmpty ?? false};
        }
        return null;
      },
    );
  });

  group('clipboard', () {
    test('copied checklist and bold text keep their style', () async {
      final editor = _editor([
        todoListNode(checked: true, text: 'Milk'),
        paragraphNode(
          delta: Delta()
            ..insert('Eggs ')
            ..insert('now', attributes: {AppFlowyRichTextKeys.bold: true}),
        ),
        paragraphNode(),
      ]);
      editor.selection = _range(0, 0, 1, 8);
      await copySelection(editor);
      expect(_clipboard, 'Milk\nEggs now');
      editor.selection = _caret(2, 0);
      await pasteClipboard(editor);

      expect(_lines(editor), ['Milk', 'Eggs now', 'Milk', 'Eggs now']);
      expect(_types(editor), ['todo_list', 'paragraph', 'todo_list', 'paragraph']);
      expect(editor.getNodeAtPath([3])!.delta!.last.attributes, {AppFlowyRichTextKeys.bold: true});
      expect(editor.selection, _caret(3, 8));
    });

    test('a copied divider keeps the lines around it', () async {
      final editor = _editor([
        bulletedListNode(text: 'a'),
        dividerNode(),
        paragraphNode(text: 'b'),
        paragraphNode(text: 'xy'),
      ]);
      editor.selection = _range(0, 0, 2, 1);
      await copySelection(editor);
      editor.selection = _caret(3, 1);
      await pasteClipboard(editor);
      expect(_lines(editor), ['a', 'divider', 'b', 'xa', 'divider', 'by']);

      // The selection can also start or end on the divider.
      editor.selection = Selection(
        start: Position(path: [1]),
        end: Position(path: [1], offset: 1),
      );
      await copySelection(editor);
      editor.selection = _caret(5, 1);
      await pasteClipboard(editor);
      expect(_lines(editor).last, endsWith('y'));
    });

    test('cut removes the text and paste puts it back', () async {
      final editor = _editor([paragraphNode(text: 'one two three')]);
      editor.selection = _range(0, 4, 0, 8);
      await cutSelection(editor);
      expect(_lines(editor), ['one three']);
      expect(editor.selection, _caret(0, 4));
      await pasteClipboard(editor);
      expect(_lines(editor), ['one two three']);
      expect(editor.selection, _caret(0, 8));
    });

    test('a backward selection copies the same text', () async {
      final editor = _editor([paragraphNode(text: 'one two three')]);
      editor.selection = _range(0, 7, 0, 4);
      await copySelection(editor);
      expect(_clipboard, 'two');
    });

    test('lines from another app split the line at the caret', () async {
      final editor = _editor([headingNode(level: 1, text: 'abcd'), paragraphNode(text: 'end')]);
      _clipboard = '1\r\n# 2\r\n';
      editor.selection = _caret(0, 2);
      await pasteClipboard(editor);
      expect(_lines(editor), ['ab1', '# 2cd', 'end']);
      expect(_types(editor), ['heading', 'paragraph', 'paragraph']);
      expect(editor.selection, _caret(1, 3));
    });

    test('lines pasted into a checked item become unchecked items', () async {
      final editor = _editor([todoListNode(checked: true, text: 'a')]);
      _clipboard = 'b\nc';
      editor.selection = _caret(0, 1);
      await pasteClipboard(editor);
      expect(_lines(editor), ['ab', 'c']);
      expect(_types(editor), ['todo_list', 'todo_list']);
      expect(editor.getNodeAtPath([1])!.attributes[TodoListBlockKeys.checked], false);
    });

    test('only a web address becomes a link', () async {
      final editor = _editor([paragraphNode()]);
      _clipboard = '2024: see https://example.com/a.';
      editor.selection = _caret(0, 0);
      await pasteClipboard(editor);
      final parts = editor.getNodeAtPath([0])!.delta!.whereType<TextInsert>().toList();
      expect([for (final part in parts) part.text], ['2024: see ', 'https://example.com/a', '.']);
      expect(
        [for (final part in parts) part.attributes?[AppFlowyRichTextKeys.href]],
        [null, 'https://example.com/a', null],
      );
    });

    test('paste replaces a range across lines', () async {
      final editor = _editor([paragraphNode(text: 'hello'), paragraphNode(text: 'world')]);
      _clipboard = 'X';
      editor.selection = _range(0, 2, 1, 3);
      await pasteClipboard(editor);
      expect(_lines(editor), ['heXld']);
    });
  });

  group('menu', () {
    Future<EditorState> mount(WidgetTester tester, {bool readOnly = false}) async {
      final editor = _editor([for (var i = 0; i < 4; i++) paragraphNode(text: 'line number $i')]);
      final scroll = EditorScrollController(editorState: editor);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: notesTheme(Brightness.light),
          localizationsDelegates: localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.only(top: 200),
              child: NoteEditMenu(
                editor: editor,
                scroll: scroll.offsetNotifier,
                readOnly: readOnly,
                child: AppFlowyEditor(
                  editorState: editor,
                  editorScrollController: scroll,
                  footer: const SizedBox(height: 460),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return editor;
    }

    Future<void> select(WidgetTester tester, EditorState editor, Selection? selection) async {
      editor.updateSelectionWithReason(selection, reason: SelectionUpdateReason.uiEvent);
      await tester.pumpAndSettle();
    }

    List<String> shown() => [
      for (final button in find.byType(CupertinoTextSelectionToolbarButton).evaluate())
        CupertinoTextSelectionToolbarButton.getButtonLabel(
          button,
          (button.widget as CupertinoTextSelectionToolbarButton).buttonItem!,
        ),
    ];

    testWidgets('a range offers Cut, Copy, Paste and Select All', (tester) async {
      _clipboard = 'x';
      final editor = await mount(tester);
      await select(tester, editor, _range(0, 0, 0, 4));
      expect(shown(), ['Cut', 'Copy', 'Paste', 'Select All']);

      await tester.tap(find.text('Cut'));
      await tester.pumpAndSettle();
      expect(_clipboard, 'line');
      expect(_lines(editor).first, ' number 0');
      expect(shown(), isEmpty);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a second tap on the caret opens the menu and a third closes it', (tester) async {
      _clipboard = 'x';
      final editor = await mount(tester);
      final caret = _caret(1, 4);
      await select(tester, editor, caret);
      expect(shown(), isEmpty);
      for (final open in [true, false, true]) {
        await select(tester, editor, null);
        await select(tester, editor, caret);
        // The editor reports the same caret again without a touch.
        unawaited(editor.updateSelectionWithReason(caret));
        await tester.pumpAndSettle();
        expect(shown(), open ? ['Paste', 'Select All'] : isEmpty);
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.tap(find.text('Select All'));
      await tester.pumpAndSettle();
      expect(shown(), ['Cut', 'Copy', 'Paste']);
    });

    testWidgets('a long paste over a word keeps its styles and shows the caret', (tester) async {
      final editor = await mount(tester);
      _clipboard = [for (var i = 0; i < 40; i++) 'pasted $i'].join('\n');
      await select(tester, editor, _range(3, 0, 3, 13));
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(_lines(editor).last, 'pasted 39');
      final caret = editor.selectionRects().last;
      expect(caret.top, greaterThan(200));
      expect(caret.bottom, lessThan(600));

      // A copied title replaces a selected line as a title.
      editor.document.insert([0], [headingNode(level: 1, text: 'Plan')]);
      editor.document.insert([1], [paragraphNode(text: 'zz')]);
      editor.selection = _range(0, 0, 0, 4);
      await copySelection(editor);
      editor.selection = _range(1, 0, 1, 2);
      final paste = pasteClipboard(editor);
      await tester.pumpAndSettle();
      await paste;
      expect(_types(editor).take(2), ['heading', 'heading']);
    });

    testWidgets('a tap below the text opens the menu only when the caret is there', (tester) async {
      _clipboard = 'x';
      final editor = await mount(tester);
      final end = _caret(3, 13);
      // The editor first moves the caret near the tap, then to the end.
      Future<void> tapBelow({required bool onCaret}) async {
        unawaited(
          editor.updateSelectionWithReason(_caret(3, 2), reason: SelectionUpdateReason.uiEvent),
        );
        unawaited(
          editor.updateSelectionWithReason(
            end,
            reason: SelectionUpdateReason.uiEvent,
            extraInfo: {openEditMenuKey: onCaret},
          ),
        );
        await tester.pumpAndSettle();
      }

      await tapBelow(onCaret: false);
      expect(shown(), isEmpty);
      await tapBelow(onCaret: true);
      expect(shown(), ['Paste', 'Select All']);
      await tapBelow(onCaret: true);
      expect(shown(), isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a read-only note offers only Copy and Select All', (tester) async {
      _clipboard = 'x';
      final editor = await mount(tester, readOnly: true);
      await select(tester, editor, _range(0, 0, 0, 4));
      expect(shown(), ['Copy', 'Select All']);
    });

    testWidgets('a new page closes the menu', (tester) async {
      final editor = await mount(tester);
      await select(tester, editor, _range(0, 0, 0, 4));
      expect(shown(), ['Cut', 'Copy', 'Select All']);
      showCupertinoDialog<void>(
        context: tester.element(find.byType(NoteEditMenu)),
        builder: (_) => const SizedBox(),
      );
      await tester.pumpAndSettle();
      expect(shown(), isEmpty);
    });
  });
}
