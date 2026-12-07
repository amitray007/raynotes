import 'package:appflowy_editor/appflowy_editor.dart';

enum TableEdit { rowAbove, rowBelow, columnLeft, columnRight, deleteRow, deleteColumn, deleteTable }

/// The table cell that holds the caret.
typedef TableSpot = ({Node table, int row, int col});

/// The cell around the caret, or null when the caret is outside a table.
TableSpot? tableCellAt(EditorState state) {
  final selection = state.selection;
  if (selection == null) return null;
  final cell = state
      .getNodeAtPath(selection.end.path)
      ?.findParent((n) => n.type == TableCellBlockKeys.type);
  final table = cell?.parent;
  if (cell == null || table == null || table.type != TableBlockKeys.type) return null;
  final row = cell.attributes[TableCellBlockKeys.rowPosition];
  final col = cell.attributes[TableCellBlockKeys.colPosition];
  return row is int && col is int ? (table: table, row: row, col: col) : null;
}

/// Adds or removes a row, a column or the whole table around [cell], then
/// puts the caret back in the table, or next to it when the table is gone.
Future<void> editTable(EditorState state, TableSpot cell, TableEdit edit) async {
  final (:table, :row, :col) = cell;
  final path = table.path;
  switch (edit) {
    case TableEdit.rowAbove:
      TableActions.add(table, row, state, TableDirection.row);
    case TableEdit.rowBelow:
      TableActions.add(table, row + 1, state, TableDirection.row);
    case TableEdit.columnLeft:
      TableActions.add(table, col, state, TableDirection.col);
    case TableEdit.columnRight:
      TableActions.add(table, col + 1, state, TableDirection.col);
    case TableEdit.deleteRow:
      TableActions.delete(table, row, state, TableDirection.row);
    case TableEdit.deleteColumn:
      TableActions.delete(table, col, state, TableDirection.col);
    case TableEdit.deleteTable:
      await _deleteTable(state, table);
  }
  await Future<void>.delayed(Duration.zero);
  _placeCaret(state, path);
}

/// Deletes the table; a note never ends up without a line to type in.
Future<void> _deleteTable(EditorState state, Node table) async {
  if (state.document.root.children.length == 1) {
    await state.apply(state.transaction..insertNode(table.path.next, paragraphNode()));
  }
  await state.apply(state.transaction..deleteNode(table), withUpdateSelection: false);
}

void _placeCaret(EditorState state, Path tablePath) {
  final root = state.document.root.children;
  final at = state.getNodeAtPath(tablePath);
  state.selection = at?.type == TableBlockKeys.type
      ? Selection.collapsed(Position(path: [...tablePath, 0, 0]))
      : Selection.collapsed(Position(path: at != null ? tablePath : root.last.path, offset: 0));
}
