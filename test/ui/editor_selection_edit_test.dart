import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart' show MaterialApp, Scaffold, TextEditingValue, TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/editor/editor_commands.dart';
import 'package:raynotes/ui/editor/note_clipboard.dart';
import 'package:raynotes/ui/editor/table_tools.dart';

Node _line(String text) => paragraphNode(text: text);

Node _item(String text, [List<Node> children = const []]) =>
    bulletedListNode(text: text, children: children);

Node _photo() => imageNode(url: 'rnblob:photo');

EditorState _editor(List<Node> blocks) {
  final editor = EditorState(
    document: Document(root: pageNode(children: blocks)),
  );
  addTearDown(editor.dispose);
  return editor;
}

Selection _select(Path from, int start, Path to, int end) => Selection(
  start: Position(path: from, offset: start),
  end: Position(path: to, offset: end),
);

/// Each block as `type:text`, with two spaces per level of nesting.
List<String> _outline(EditorState editor) {
  List<String> read(Node node, String indent) => [
    for (final child in node.children) ...[
      '$indent${child.type}:${child.delta?.toPlainText() ?? child.attributes['url'] ?? ''}',
      ...read(child, '$indent  '),
    ],
  ];
  return read(editor.document.root, '');
}

Future<void> _undoAll(EditorState editor) async {
  while (editor.undoManager.undoStack.isNonEmpty) {
    editor.undoManager.undo();
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a refused edit does not reach the next note', () async {
    final readOnly = _editor([_line('Private line')])..editable = false;
    await readOnly.apply(readOnly.transaction..insertText(readOnly.getNodeAtPath([0])!, 0, 'x'));
    final other = _editor([_line('Title'), _line('Body')]);
    await other.apply(other.transaction..insertText(other.getNodeAtPath([1])!, 4, '!'));
    expect(_outline(other), ['paragraph:Title', 'paragraph:Body!']);
  });

  group('deleting a selection', () {
    test('that ends on a photo keeps the text before it and typing still works', () async {
      final editor = _editor([_line('Hello world'), _photo(), _line('after')]);
      await editor.deleteSelection(_select([0], 5, [1], 1));
      expect(_outline(editor), ['paragraph:Hello', 'paragraph:after']);
      await editor.insertTextAtCurrentSelection('!');
      expect(_outline(editor), ['paragraph:Hello!', 'paragraph:after']);
      await _undoAll(editor);
      expect(_outline(editor), ['paragraph:Hello world', 'image:rnblob:photo', 'paragraph:after']);
    });

    test('that starts on a photo removes the photo and keeps the unselected text', () async {
      final before = ['paragraph:top', 'image:rnblob:photo', 'paragraph:cut this, keep this'];
      final editor = _editor([_line('top'), _photo(), _line('cut this, keep this')]);
      await editor.deleteSelection(_select([1], 1, [2], 10));
      expect(_outline(editor), ['paragraph:top', 'paragraph:keep this']);
      expect(editor.selection, Selection.collapsed(Position(path: [1])));
      await _undoAll(editor);
      expect(_outline(editor), before);
    });

    test('of photos only leaves a line to type on', () async {
      final editor = _editor([_photo(), dividerNode()]);
      await editor.deleteSelection(_select([0], 0, [1], 1));
      expect(_outline(editor), ['paragraph:']);
    });

    test('that ends in a nested line keeps the lines below it', () async {
      final blocks = [
        _line('A'),
        _item('B', [
          _item('C', [_item('C1')]),
          _item('D'),
        ]),
        _line('end'),
      ];
      final editor = _editor(blocks);
      final before = _outline(editor);
      editor.selection = _select([0], 1, [1, 0], 1);
      await cutSelection(editor);
      expect(_outline(editor), [
        'paragraph:A',
        '  bulleted_list:C1',
        '  bulleted_list:D',
        'paragraph:end',
      ]);
      await _undoAll(editor);
      expect(_outline(editor), before);
    });

    Node table() => TableNode.fromList([
      ['a1', 'a2'],
      ['b1', 'b2'],
    ]).node;
    String cells(EditorState editor, int index) => editor.document.root.children[index].children
        .map((cell) => cell.children.single.delta!.toPlainText())
        .join(' ');

    for (final (name, from, to, texts, left) in [
      ('text and a table', ([0], 1), ([1], 1), null, ['paragraph:o', 'paragraph:end']),
      ('text and all cells', ([0], 1), ([1, 3, 0], 2), null, ['paragraph:o', 'paragraph:end']),
      ('text and some cells', ([0], 1), ([1, 1, 0], 1), ' 2 b1 b2', null),
      ('some cells and text', ([1, 2, 0], 1), ([2], 1), 'a1 a2 b ', null),
      ('all cells and text', ([1, 0, 0], 0), ([2], 1), null, ['paragraph:one', 'paragraph:nd']),
      ('cells of one table', ([1, 0, 0], 1), ([1, 2, 0], 1), 'a  1 b2', null),
    ]) {
      test('over $name', () async {
        final editor = _editor([_line('one'), table(), _line('end')]);
        final before = editor.document.toJson();
        await editor.deleteSelection(_select(from.$1, from.$2, to.$1, to.$2));
        if (texts != null) expect(cells(editor, 1), texts);
        if (left != null) expect(_outline(editor), left);
        expect(editor.getNodeAtPath(editor.selection!.start.path)?.delta, isNotNull);
        await _undoAll(editor);
        expect(editor.document.toJson(), before);
      });
    }

    test('from a cell into a nested line keeps the lines around it', () async {
      final editor = _editor([
        table(),
        _item('B', [
          _item('CD', [_item('C1')]),
          _item('E'),
        ]),
      ]);
      final before = editor.document.toJson();
      await editor.deleteSelection(_select([0, 3, 0], 1, [1, 0], 1));
      expect(cells(editor, 0), 'a1 a2 b1 b');
      expect(_outline(editor).skip(9), [
        'bulleted_list:D',
        '  bulleted_list:C1',
        '  bulleted_list:E',
      ]);
      await _undoAll(editor);
      expect(editor.document.toJson(), before);
    });

    test('from a photo to a table that fills the note leaves a line', () async {
      final editor = _editor([_photo(), table()]);
      await editor.deleteSelection(_select([0], 0, [1, 3, 0], 2));
      expect(_outline(editor), ['paragraph:']);
    });

    testWidgets('that starts on a photo by typing keeps the letters in order', (tester) async {
      final editor = _editor([_line('top'), _photo(), _line('cut this, keep this')]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AppFlowyEditor(editorState: editor)),
        ),
      );
      await tester.pumpAndSettle();
      editor.selection = _select([1], 1, [2], 10);
      await tester.pumpAndSettle();
      final value = TextEditingValue.fromJSON(tester.testTextInput.editingState!);
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: value.text.replaceRange(value.selection.start, value.selection.end, 'x'),
          selection: TextSelection.collapsed(offset: value.selection.start + 1),
        ),
      );
      await tester.pumpAndSettle();
      expect(_outline(editor), ['paragraph:top', 'paragraph:xkeep this']);
      expect(editor.selection, Selection.collapsed(Position(path: [1], offset: 1)));
      await tester.pump(const Duration(seconds: 2));
    });

    test('inside one parent leaves its other children alone', () async {
      final editor = _editor([
        _item('B', [_item('C'), _item('D'), _item('E')]),
      ]);
      await editor.deleteSelection(_select([0], 1, [0, 1], 1));
      expect(_outline(editor), ['bulleted_list:B', '  bulleted_list:E']);
    });
  });

  group('a line style over a selection', () {
    test('keeps photos and tables', () async {
      final editor = _editor([
        _line('a'),
        _photo(),
        TableNode.fromList([
          ['x', 'y'],
        ]).node,
        _line('b'),
      ]);
      final before = _outline(editor);
      editor.selection = _select([0], 0, [3], 1);
      await toggleChecklist(editor);
      expect(_outline(editor), [
        'todo_list:a',
        ...before.sublist(1, before.length - 1),
        'todo_list:b',
      ]);
      await toggleChecklist(editor);
      expect(_outline(editor), before);
    });

    test('changes nested lines once', () async {
      final editor = _editor([
        _item('parent', [
          _item('child', [_item('grandchild')]),
        ]),
      ]);
      final before = _outline(editor);
      editor.selection = _select([0], 0, [0, 0, 0], 5);
      await toggleChecklist(editor);
      expect(_outline(editor), [
        'todo_list:parent',
        '  todo_list:child',
        '    todo_list:grandchild',
      ]);
      await _undoAll(editor);
      expect(_outline(editor), before);
    });
  });

  group('tables', () {
    Node table() => TableNode.fromList([
      ['a', 'b'],
      ['c', 'd'],
    ]).node;

    for (final edit in TableEdit.values.where((edit) => edit != TableEdit.deleteTable)) {
      test('one undo reverts ${edit.name}', () async {
        final editor = _editor([table(), _line('')]);
        final before = editor.document.toJson();
        editor.selection = Selection.collapsed(Position(path: [0, 0, 0]));
        await editTable(editor, tableCellAt(editor)!, edit);
        final edited = editor.getNodeAtPath([0])!;
        expect(edited.children, hasLength(edit.name.startsWith('delete') ? 2 : 6));
        expect(
          TableNode(node: edited).colsLen * TableNode(node: edited).rowsLen,
          edited.children.length,
        );
        editor.undoManager.undo();
        await Future<void>.delayed(Duration.zero);
        expect(editor.document.toJson(), before);
      });
    }

    test('a table saved with the wrong size opens with all its cells', () {
      final broken = table()..updateAttributes({TableBlockKeys.rowsLen: 1});
      broken.children[1].updateAttributes({TableCellBlockKeys.rowPosition: 0});
      final root = pageNode(children: [broken]);
      repairTables(root);
      final repaired = TableNode(node: root.children.single);
      expect(
        [
          for (var col = 0; col < 2; col++)
            for (var row = 0; row < 2; row++)
              repaired.getCell(col, row).children.single.delta!.toPlainText(),
        ],
        ['a', 'b', 'c', 'd'],
      );
    });

    test('a table saved with half a row gets the missing cell', () {
      final broken = table();
      broken.children[1].insertAfter(
        Node(
          type: TableCellBlockKeys.type,
          attributes: {TableCellBlockKeys.colPosition: 0, TableCellBlockKeys.rowPosition: 2},
          children: [_line('new')],
        ),
      );
      final root = pageNode(children: [broken]);
      repairTables(root);
      final repaired = TableNode(node: root.children.single);
      expect((repaired.colsLen, repaired.rowsLen), (2, 3));
      expect(
        [
          for (var col = 0; col < 2; col++)
            for (var row = 0; row < 3; row++)
              repaired.getCell(col, row).children.single.delta!.toPlainText(),
        ],
        ['a', 'b', 'new', 'c', 'd', ''],
      );
    });
  });
}
