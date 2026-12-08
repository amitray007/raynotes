import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_toolbar.dart';
import 'package:raynotes/ui/editor/table_tools.dart';

EditorState withTable() {
  final table = TableNode.fromList([
    ['a', 'c'],
    ['b', 'd'],
  ]);
  return EditorState(
    document: Document.blank()..insert([0], [table.node, paragraphNode(text: 'after')]),
  )..selection = Selection.collapsed(Position(path: [0, 0, 0]));
}

List<List<String>> grid(EditorState e) {
  final table = e.getNodeAtPath([0])!;
  final rows = table.attributes['rowsLen'] as int;
  final cols = table.attributes['colsLen'] as int;
  String cell(int r, int c) => table.children
      .firstWhere((n) => n.attributes['rowPosition'] == r && n.attributes['colPosition'] == c)
      .children
      .first
      .delta!
      .toPlainText();
  return [
    for (var r = 0; r < rows; r++) [for (var c = 0; c < cols; c++) cell(r, c)],
  ];
}

Future<void> edit(EditorState e, TableEdit edit) async {
  final spot = tableCellAt(e)!;
  await editTable(e, spot, edit);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Table Actions keeps the cell selection and works on the first tap', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.reset);
    final editor = withTable()..selection = null;

    await tester.pumpWidget(
      MaterialApp(
        theme: notesTheme(Brightness.light),
        builder: (_, child) => lg.GlassFrostedScope(chrome: true, overlays: true, child: child!),
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              AppFlowyEditor(editorState: editor),
              Builder(
                builder: (context) => Positioned(
                  bottom: MediaQuery.viewInsetsOf(context).bottom + 6,
                  left: 0,
                  right: 0,
                  child: ValueListenableBuilder(
                    valueListenable: editor.selectionNotifier,
                    builder: (_, selection, _) => selection == null
                        ? const SizedBox.shrink()
                        : KeyboardToolbar(
                            editor: editor,
                            onDismiss: () {},
                            onAttach: (_) {},
                            onChecklistAction: (_) {},
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    editor.selection = Selection.collapsed(Position(path: [0, 0, 0]));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    final actions = find.bySemanticsLabel('Table Actions');
    Future<void> choose(String label) async {
      await tester.tap(actions);
      await tester.pumpAndSettle();
      final row = find.text(label);
      expect(tester.getRect(row).bottom, lessThanOrEqualTo(524));
      expect(tableCellAt(editor), isNotNull);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    await choose('Add Row Below');
    expect(grid(editor), hasLength(3));
    await choose('Add Column Right');
    expect(grid(editor).first, hasLength(3));

    await tester.pumpWidget(const SizedBox.shrink());
    editor.dispose();
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  test('the caret in a cell finds its row and column', () {
    final e = withTable();
    e.selection = Selection.collapsed(Position(path: [0, 3, 0]));
    final spot = tableCellAt(e)!;
    expect((spot.row, spot.col), (1, 1));
    e.selection = Selection.collapsed(Position(path: [1]));
    expect(tableCellAt(e), isNull);
  });

  test('rows and columns are added around the caret', () async {
    final e = withTable();
    await edit(e, TableEdit.rowBelow);
    expect(grid(e), [
      ['a', 'b'],
      ['', ''],
      ['c', 'd'],
    ]);
    await edit(e, TableEdit.columnLeft);
    expect(grid(e).first, ['', 'a', 'b']);
    await edit(e, TableEdit.rowAbove);
    expect(grid(e).first, ['', '', '']);
    expect(grid(e), hasLength(4));
    await edit(e, TableEdit.columnRight);
    expect(grid(e).first, hasLength(4));
  });

  test('rows and columns are deleted', () async {
    final e = withTable();
    await edit(e, TableEdit.deleteRow);
    expect(grid(e), [
      ['c', 'd'],
    ]);
    await edit(e, TableEdit.deleteColumn);
    expect(grid(e), [
      ['d'],
    ]);
  });

  test('Delete Table leaves the lines around it', () async {
    final e = withTable();
    await edit(e, TableEdit.deleteTable);
    expect(e.document.root.children.map((n) => n.type), ['paragraph']);
    expect(e.getNodeAtPath([0])!.delta!.toPlainText(), 'after');
  });
}
