import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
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
