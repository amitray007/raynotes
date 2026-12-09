import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/editor/editor_commands.dart';
import 'package:raynotes/ui/editor/editor_shortcuts.dart';
import 'package:raynotes/ui/editor/find_in_note.dart';
import 'package:raynotes/ui/editor/markdown.dart';

EditorState editorWith(String text) =>
    EditorState(document: Document.blank()..insert([0], [paragraphNode(text: text)]));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normalizeUrl adds https only when there is no scheme', () {
    expect(normalizeUrl(' example.com/a '), 'https://example.com/a');
    expect(normalizeUrl('http://x.org'), 'http://x.org');
    expect(normalizeUrl('mailto:me@x.org'), 'mailto:me@x.org');
    expect(normalizeUrl(''), '');
  });

  test('a link on selected text replaces it with the name', () async {
    final editor = editorWith('Read the docs today');
    final selection = Selection.single(path: [0], startOffset: 9, endOffset: 13);
    await setLink(editor, selection, name: 'guide', url: 'example.com');
    final node = editor.getNodeAtPath([0])!;
    expect(node.delta!.toPlainText(), 'Read the guide today');
    final linked = Selection.single(path: [0], startOffset: 9, endOffset: 14);
    expect(linkAt(editor, linked), 'https://example.com');
    expect(linkAt(editor, Selection.single(path: [0], startOffset: 0, endOffset: 4)), isNull);

    await removeLink(editor, linked);
    expect(linkAt(editor, linked), isNull);
  });

  test('a link with nothing selected inserts the address', () async {
    final editor = editorWith('See ');
    await setLink(
      editor,
      Selection.collapsed(Position(path: [0], offset: 4)),
      name: '',
      url: 'x.org',
    );
    expect(editor.getNodeAtPath([0])!.delta!.toPlainText(), 'See https://x.org');
  });

  test('Monostyled is a paragraph style that Body clears', () async {
    final editor = editorWith('let x = 1');
    editor.selection = Selection.collapsed(Position(path: [0]));
    await applyBlockStyle(editor, BlockStyle.monostyled);
    expect(blockStyleOf(editor.getNodeAtPath([0])), BlockStyle.monostyled);
    await applyBlockStyle(editor, BlockStyle.body);
    expect(blockStyleOf(editor.getNodeAtPath([0])), BlockStyle.body);
  });

  test('Markdown keeps links and writes Monostyled lines as code', () async {
    final editor = editorWith('See guide');
    await setLink(
      editor,
      Selection.single(path: [0], startOffset: 4, endOffset: 9),
      name: '',
      url: 'x.org',
    );
    editor.selection = Selection.collapsed(Position(path: [0]));
    final withCode = editor.transaction
      ..insertNode([1], paragraphNode(text: 'let x = 1', attributes: {monostyledKey: true}));
    await editor.apply(withCode);
    final markdown = await noteToMarkdown(Map<String, Object?>.from(editor.document.toJson()));
    expect(markdown, contains('See [guide](https://x.org)'));
    expect(markdown, contains('`let x = 1`'));
  });

  test('note links round-trip and stay apart from web links', () {
    expect(noteIdFromLink(noteLink('abc-1')), 'abc-1');
    expect(noteIdFromLink('https://x.org'), isNull);
    expect(normalizeUrl(noteLink('abc-1')), noteLink('abc-1'));
  });

  test('typing >> removes the first > and opens the note picker', () async {
    final editor = editorWith('See >');
    editor.selection = Selection.collapsed(Position(path: [0], offset: 5));
    var opened = 0;
    final event = quickNoteLinkEvent(() => opened++);
    expect(await event.handler(editor), isTrue);
    expect(editor.getNodeAtPath([0])!.delta!.toPlainText(), 'See ');
    expect(opened, 1);

    final plain = editorWith('a');
    plain.selection = Selection.collapsed(Position(path: [0], offset: 1));
    expect(await event.handler(plain), isFalse);
  });

  test('Mark as Checked ticks selected items, then unticks them', () async {
    final editor = EditorState(
      document: Document.blank()
        ..insert(
          [0],
          [todoListNode(checked: false, text: 'Milk'), todoListNode(checked: true, text: 'Eggs')],
        ),
    );
    editor.selection = Selection(
      start: Position(path: [0]),
      end: Position(path: [1], offset: 2),
    );
    bool checked(int i) => editor.getNodeAtPath([i])!.attributes['checked'] == true;
    await toggleChecked(editor);
    expect([checked(0), checked(1)], [true, true]);
    await toggleChecked(editor);
    expect([checked(0), checked(1)], [false, false]);
  });

  test('every Notes shortcut uses key names the editor knows', () {
    for (final event in notesCommandShortcuts(onLink: () {})) {
      for (final binding in event.keybindings) {
        expect(() => binding.keyCode, returnsNormally, reason: event.key);
      }
    }
  });

  group('collapsible headings', () {
    EditorState outline() => EditorState(
      document: Document.blank()
        ..insert(
          [0],
          [
            headingNode(level: 2, text: 'Trip'),
            paragraphNode(text: 'Flights'),
            headingNode(level: 3, text: 'Hotels'),
            paragraphNode(text: 'Alfama'),
            headingNode(level: 2, text: 'Budget'),
            paragraphNode(text: 'Food'),
          ],
        ),
    );
    List<String> visible(EditorState e) => [
      for (final n in e.document.root.children)
        if (!isHiddenByCollapse(n)) n.delta!.toPlainText(),
    ];

    test('a collapsed heading folds its section, subheadings included', () async {
      final editor = outline();
      await toggleCollapsed(editor, editor.getNodeAtPath([0])!);
      expect(visible(editor), ['Trip', 'Budget', 'Food']);
      await toggleCollapsed(editor, editor.getNodeAtPath([0])!);
      expect(visible(editor), ['Trip', 'Flights', 'Hotels', 'Alfama', 'Budget', 'Food']);
    });

    test('a collapsed subheading folds only its own lines', () async {
      final editor = outline();
      await toggleCollapsed(editor, editor.getNodeAtPath([2])!);
      expect(visible(editor), ['Trip', 'Flights', 'Hotels', 'Budget', 'Food']);
    });

    test('collapsing moves a caret out of the folded lines', () async {
      final editor = outline();
      editor.selection = Selection.collapsed(Position(path: [3], offset: 2));
      await toggleCollapsed(editor, editor.getNodeAtPath([2])!);
      expect(editor.selection, Selection.collapsed(Position(path: [2], offset: 6)));
    });
  });

  group('list styles', () {
    test('a list style applies, switches and toggles back to text', () async {
      final editor = editorWith('Milk');
      editor.selection = Selection.collapsed(Position(path: [0], offset: 2));
      await applyListStyle(editor, ListStyle.bulleted);
      expect(listStyleOf(editor.getNodeAtPath([0])), ListStyle.bulleted);
      await applyListStyle(editor, ListStyle.dashed);
      expect(listStyleOf(editor.getNodeAtPath([0])), ListStyle.dashed);
      expect(editor.getNodeAtPath([0])!.delta!.toPlainText(), 'Milk');
      await applyListStyle(editor, ListStyle.dashed);
      expect(editor.getNodeAtPath([0])!.type, ParagraphBlockKeys.type);
      await applyListStyle(editor, ListStyle.monostyled);
      expect(listStyleOf(editor.getNodeAtPath([0])), ListStyle.monostyled);
      await applyListStyle(editor, ListStyle.quote);
      expect(listStyleOf(editor.getNodeAtPath([0])), ListStyle.quote);
    });

    test('a divider is inserted below the line', () async {
      final editor = editorWith('Milk');
      editor.selection = Selection.collapsed(Position(path: [0], offset: 0));
      await applyListStyle(editor, ListStyle.divider);
      expect(editor.getNodeAtPath([1])!.type, DividerBlockKeys.type);
    });

    test('a dashed line exports as a dash item and a bullet as a star', () async {
      final editor = EditorState(
        document: Document.blank()
          ..insert([0], [paragraphNode(text: 'a'), paragraphNode(text: 'b')]),
      );
      editor.selection = Selection.collapsed(Position(path: [0], offset: 0));
      await applyListStyle(editor, ListStyle.dashed);
      editor.selection = Selection.collapsed(Position(path: [1], offset: 0));
      await applyListStyle(editor, ListStyle.bulleted);
      final markdown = await noteToMarkdown(Map<String, Object?>.from(editor.document.toJson()));
      expect(markdown.trim().split('\n'), ['- a', '* b']);
    });
  });

  group('text colors', () {
    final pink = textColors[1];

    test('a color applies to the selection and the default removes it', () async {
      final editor = editorWith('Hello world');
      editor.selection = Selection.single(path: [0], startOffset: 0, endOffset: 5);
      await applyTextColor(editor, pink);
      expect(isTextColorActive(editor, pink), isTrue);
      expect(isTextColorActive(editor, textColors[0]), isFalse);
      editor.selection = Selection.single(path: [0], startOffset: 6, endOffset: 11);
      expect(isTextColorActive(editor, pink), isFalse);
      editor.selection = Selection.single(path: [0], startOffset: 0, endOffset: 5);
      await applyTextColor(editor, textColors[0]);
      expect(isTextColorActive(editor, pink), isFalse);
      expect(isTextColorActive(editor, textColors[0]), isTrue);
    });

    test('colors do not reach the Markdown export', () async {
      final editor = editorWith('Hello');
      editor.selection = Selection.single(path: [0], startOffset: 0, endOffset: 5);
      await applyTextColor(editor, pink);
      expect(
        (await noteToMarkdown(Map<String, Object?>.from(editor.document.toJson()))).trim(),
        'Hello',
      );
    });
  });

  test('find counts matches across lines, ignoring case', () {
    final editor = EditorState(
      document: Document.blank()
        ..insert(
          [0],
          [
            paragraphNode(text: 'Cat and cat'),
            paragraphNode(text: 'no match'),
            paragraphNode(text: 'CATalog'),
          ],
        ),
    );
    final matches = findMatches(editor.document, 'cat');
    expect(matches.length, 3);
    expect(matches.map((m) => m.start), [0, 8, 0]);
    expect(findMatches(editor.document, ''), isEmpty);
    final find = FindController(editor)..setQuery('cat');
    expect(find.count, '1 of 3');
    find.step(-1);
    expect(find.count, '3 of 3');
    find.setQuery('zzz');
    expect(find.count, 'No results');
  });

  group('sinkCheckedItem', () {
    EditorState checklist(List<(String, bool)> items) => EditorState(
      document: Document.blank()
        ..insert([0], [for (final (text, done) in items) todoListNode(checked: done, text: text)]),
    );
    List<String> texts(EditorState e) =>
        e.document.root.children.map((n) => n.delta!.toPlainText()).toList();

    test('moves a ticked item below the unticked ones and keeps the caret in it', () async {
      final editor = checklist([('A', false), ('B', true), ('C', false), ('D', true)]);
      editor.selection = Selection.collapsed(Position(path: [1], offset: 1));
      await sinkCheckedItem(editor, editor.getNodeAtPath([1])!);
      expect(texts(editor), ['A', 'C', 'B', 'D']);
      expect(editor.selection, Selection.collapsed(Position(path: [2], offset: 1)));
    });

    test('keeps a caret in a line it moved past', () async {
      final editor = checklist([('A', true), ('B', false), ('C', false)]);
      editor.selection = Selection.collapsed(Position(path: [2], offset: 1));
      await sinkCheckedItem(editor, editor.getNodeAtPath([0])!);
      expect(texts(editor), ['B', 'C', 'A']);
      expect(editor.selection, Selection.collapsed(Position(path: [1], offset: 1)));
    });

    test('leaves an unticked item and a last item where they are', () async {
      final editor = checklist([('A', false), ('B', true)]);
      await sinkCheckedItem(editor, editor.getNodeAtPath([0])!);
      await sinkCheckedItem(editor, editor.getNodeAtPath([1])!);
      expect(texts(editor), ['A', 'B']);
    });
  });
}
