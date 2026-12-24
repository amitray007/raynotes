import 'dart:math' as math;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../widgets/dialogs.dart';
import 'editor_style.dart';
import 'editor_surface.dart';

enum TableEdit { rowAbove, rowBelow, columnLeft, columnRight, deleteRow, deleteColumn, deleteTable }

/// The table cell that holds the caret.
typedef TableSpot = ({Node table, int row, int col});

/// The cell around the caret, or null when the caret is outside a table.
TableSpot? tableCellAt(EditorState state) {
  final path = state.selection?.end.path;
  if (path == null || path.length < 2) return null;
  final cell = state.getNodeAtPath(path)?.findParent((n) => n.type == TableCellBlockKeys.type);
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

/// Rebuilds the size and cell positions of tables that do not add up, which the
/// editor cannot draw. Undo could save such a table up to version 0.6.5. Cells
/// are stored column by column, so their order gives the positions back. When
/// a row is only half there, each cell still knows its column.
void repairTables(Node root) {
  for (final node in root.children) {
    if (node.type == TableBlockKeys.type) {
      _repairTable(node);
    } else {
      repairTables(node);
    }
  }
}

void _repairTable(Node table) {
  final cells = table.children;
  final columns = table.attributes[TableBlockKeys.colsLen];
  if (columns is! int || columns < 1 || cells.isEmpty) return;
  if (cells.length % columns != 0) return _fillColumns(table);
  final rows = cells.length ~/ columns;
  final positions = {
    for (final cell in cells)
      (
        cell.attributes[TableCellBlockKeys.colPosition],
        cell.attributes[TableCellBlockKeys.rowPosition],
      ),
  };
  final complete = [
    for (var col = 0; col < columns; col++)
      for (var row = 0; row < rows; row++) positions.contains((col, row)),
  ].every((found) => found);
  if (complete && table.attributes[TableBlockKeys.rowsLen] == rows) return;
  table.updateAttributes({TableBlockKeys.rowsLen: rows});
  for (final (index, cell) in cells.indexed) {
    cell.updateAttributes({
      TableCellBlockKeys.colPosition: index ~/ rows,
      TableCellBlockKeys.rowPosition: index % rows,
    });
  }
}

void _fillColumns(Node table) {
  final columns = <int, List<Node>>{};
  for (final cell in table.children) {
    final column = cell.attributes[TableCellBlockKeys.colPosition];
    if (column is! int) return;
    (columns[column] ??= []).add(cell);
  }
  final rows = columns.values.map((cells) => cells.length).reduce(math.max);
  for (final column in columns.values) {
    for (var row = column.length; row < rows; row++) {
      final cell = Node(type: TableCellBlockKeys.type, children: [paragraphNode()]);
      column.last.insertAfter(cell);
      column.add(cell);
    }
  }
  table.updateAttributes({TableBlockKeys.colsLen: columns.length, TableBlockKeys.rowsLen: rows});
  for (final (col, column) in columns.keys.toList().indexed) {
    for (final (row, cell) in columns[column]!.indexed) {
      cell.updateAttributes({
        TableCellBlockKeys.colPosition: col,
        TableCellBlockKeys.rowPosition: row,
      });
    }
  }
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

/// Touch handles on the active column and row, drawn over the page so the
/// table sits flush with the text, as in Notes. The accessory still exposes
/// the full table menu when a handle is outside the horizontal viewport.
class TableEdges extends StatefulWidget {
  const TableEdges({super.key, required this.editor, required this.table, required this.child});

  final EditorState editor;
  final Node table;
  final Widget child;

  @override
  State<TableEdges> createState() => _TableEdgesState();
}

class _TableEdgesState extends State<TableEdges> {
  TableSpot? _cell;
  final _link = LayerLink();
  final _handles = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    _cell = _activeCell();
    _handles.show();
    widget.editor.selectionNotifier.addListener(_onSelection);
  }

  @override
  void didUpdateWidget(TableEdges oldWidget) {
    super.didUpdateWidget(oldWidget);
    _cell = _activeCell();
  }

  @override
  void dispose() {
    widget.editor.selectionNotifier.removeListener(_onSelection);
    super.dispose();
  }

  TableSpot? _activeCell() {
    if (!widget.editor.editable) return null;
    final cell = tableCellAt(widget.editor);
    return cell != null && identical(widget.table, cell.table) ? cell : null;
  }

  void _onSelection() {
    final cell = _activeCell();
    if (cell != _cell) setState(() => _cell = cell);
  }

  @override
  Widget build(BuildContext context) {
    final cell = _cell;
    final colors = NotesColors.of(context);
    final table = widget.table;
    final border =
        (table.attributes['borderWidth'] as num?)?.toDouble() ?? TableDefaults.borderWidth;
    final dimensions = cell == null ? null : TableNode(node: table);
    final rowCenter = cell == null
        ? null
        : _center(cell.row, (row) {
            final height = dimensions!.getCell(0, row).attributes[TableCellBlockKeys.height];
            return double.tryParse('$height') ?? TableDefaults.rowHeight;
          }, border);
    final colCenter = cell == null
        ? null
        : _center(cell.col, (col) {
            final width = dimensions!.getCell(col, 0).attributes[TableCellBlockKeys.width];
            return double.tryParse('$width') ?? TableDefaults.colWidth;
          }, border);
    final active = cell != null && rowCenter != null && colCenter != null;
    return LayoutBuilder(
      builder: (context, constraints) => OverlayPortal(
        controller: _handles,
        overlayChildBuilder: (context) => !active
            ? const SizedBox.shrink()
            : Stack(
                children: [
                  // The row handle sits in the left margin, the column
                  // handle on the top edge of the grid.
                  _follow(Offset(-32, tableGap + rowCenter), _handle(cell, colors, row: true)),
                  if (colCenter + 44 <= constraints.maxWidth)
                    _follow(Offset(colCenter, tableGap - 30), _handle(cell, colors, row: false)),
                ],
              ),
        child: CompositedTransformTarget(link: _link, child: widget.child),
      ),
    );
  }

  Widget _follow(Offset offset, Widget child) => CompositedTransformFollower(
    link: _link,
    showWhenUnlinked: false,
    offset: offset,
    child: Align(alignment: Alignment.topLeft, child: child),
  );

  double _center(int index, double Function(int) size, double border) {
    var start = 0.0;
    for (var i = 0; i < index; i++) {
      start += size(i) + border;
    }
    return start + size(index) / 2 - 22;
  }

  Widget _handle(TableSpot cell, NotesColors colors, {required bool row}) =>
      EditorActionMenu<TableEdit>(
        actions: row
            ? [
                MenuAction(TableEdit.rowAbove, context.l10n.addRowAbove),
                MenuAction(TableEdit.rowBelow, context.l10n.addRowBelow),
                MenuAction(TableEdit.deleteRow, context.l10n.deleteRow, destructive: true),
              ]
            : [
                MenuAction(TableEdit.columnLeft, context.l10n.addColumnLeft),
                MenuAction(TableEdit.columnRight, context.l10n.addColumnRight),
                MenuAction(TableEdit.deleteColumn, context.l10n.deleteColumn, destructive: true),
              ],
        onSelected: (edit) => editTable(widget.editor, cell, edit),
        builder: (context, open) => Semantics(
          label: row ? context.l10n.rowActions : context.l10n.columnActions,
          child: CupertinoButton(
            minimumSize: const Size(44, 44),
            padding: EdgeInsets.zero,
            onPressed: open,
            child: Icon(CupertinoIcons.ellipsis_circle, size: 18, color: colors.accent),
          ),
        ),
      );
}
