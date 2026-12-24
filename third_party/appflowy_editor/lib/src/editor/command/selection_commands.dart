import 'package:appflowy_editor/appflowy_editor.dart';

enum SelectionMoveRange {
  character,
  word,
  line,
  block,
}

enum SelectionMoveDirection {
  forward,
  backward,
}

extension SelectionTransform on EditorState {
  /// backward delete one character
  Future<bool> deleteBackward() async {
    final selection = this.selection;
    if (selection == null || !selection.isCollapsed) {
      return false;
    }
    final node = getNodeAtPath(selection.start.path);
    final delta = node?.delta;
    if (node == null || delta == null) {
      return false;
    }
    final transaction = this.transaction;
    final index = delta.prevRunePosition(selection.startIndex);
    transaction.deleteText(node, index, selection.startIndex - index);
    await apply(transaction);

    return true;
  }

  /// Deletes the selection.
  ///
  /// If the selection is collapsed, this function does nothing.
  ///
  /// If the node contains a delta, this function deletes the text in the selection,
  ///   else the node does not contain a delta, this function deletes the node.
  ///
  /// If both the first node and last node contain a delta,
  ///   this function merges the delta of the last node into the first node,
  ///   and deletes the nodes in between.
  ///
  /// If only the first node contains a delta,
  ///   this function deletes the text in the first node,
  ///   and deletes the nodes expect for the first node.
  ///
  /// For the other cases, this function just deletes all the nodes.
  Future<bool> deleteSelection(
    Selection selection, {
    List<String> ignoreNodeTypes = const [
      TableCellBlockKeys.type,
    ],
  }) async {
    // Nothing to do if the selection is collapsed.
    if (selection.isCollapsed) {
      return false;
    }

    // Normalize the selection so that it is never reversed or extended.
    selection = selection.normalized;

    // Start a new transaction.
    final transaction = this.transaction;

    // Get the nodes that are fully or partially selected.
    final nodes = getNodesInSelection(selection);
    var caret = nodes.first.delta == null
        ? Position(path: nodes.first.path)
        : selection.start;

    // If only one node is selected, then we can just delete the selected text
    // or node.
    if (nodes.length == 1) {
      // If table cell is selected, clear the cell node child.
      final node = ignoreNodeTypes.contains(nodes.first.type)
          ? nodes.first.children.first
          : nodes.first;
      if (node.delta != null) {
        transaction.deleteText(
          node,
          selection.startIndex,
          selection.length,
        );
      } else if (!ignoreNodeTypes.contains(node.parent?.type)) {
        transaction.deleteNode(node);
      }
    }

    // Otherwise, multiple nodes are selected, so we have to do more work.
    else {
      // The nodes are guaranteed to be in order, so we can determine which
      // nodes are at the beginning, middle, and end of the selection.
      assert(nodes.first.path < nodes.last.path);
      final tables = [
        _tableAround(nodes.first, ignoreNodeTypes),
        _tableAround(nodes.last, ignoreNodeTypes),
      ].nonNulls.toSet();
      final blocks = _withWholeTables(nodes, selection, tables);
      final partTables = tables
          .where((table) => blocks.any((node) => table.isParentOf(node)))
          .toSet();
      caret = partTables.isEmpty
          ? _deleteAcrossBlocks(transaction, blocks, selection)
          : _deleteAroundTables(transaction, blocks, selection, partTables);
    }

    // After the selection is deleted, we want to move the selection to the
    // beginning of the deleted selection.
    transaction.afterSelection = Selection.collapsed(caret);
    AppFlowyEditorLog.editor
        .debug(transaction.operations.map((e) => e.toString()).toString());

    // Apply the transaction.
    await apply(transaction);

    return true;
  }

  /// The table that has [node] inside one of its cells.
  Node? _tableAround(Node node, List<String> cellTypes) {
    for (var cell = node.parent; cell != null; cell = cell.parent) {
      if (cellTypes.contains(cell.type)) return cell.parent;
    }

    return null;
  }

  /// Replaces the cells of a fully selected table with the table itself, when
  /// the selection also holds something outside of that table.
  List<Node> _withWholeTables(
    List<Node> nodes,
    Selection selection,
    Set<Node> tables,
  ) {
    var result = nodes;
    for (final table in tables) {
      final inside = nodes.where(table.isParentOf).toList();
      if (inside.length == nodes.length) continue;
      final fromStart = inside.first != nodes.first ||
          (table.children.first.children.first == inside.first &&
              selection.startIndex == 0);
      final toEnd = inside.last != nodes.last ||
          (inside.last == _lastLine(table) &&
              selection.endIndex == (inside.last.delta?.length ?? 0));
      if (!fromStart || !toEnd) continue;
      result = [
        if (!nodes.contains(table)) table,
        ...result.where((node) => !table.isParentOf(node)),
      ];
    }

    return result;
  }

  Node _lastLine(Node node) =>
      node.children.isEmpty ? node : _lastLine(node.children.last);

  Position _deleteAcrossBlocks(
    Transaction transaction,
    List<Node> nodes,
    Selection selection,
  ) {
    final first = nodes.first;
    final last = nodes.last;
    final firstDelta = first.delta;
    final lastDelta = last.delta;
    final following = _linesAfterSelection(nodes);

    if (firstDelta == null) {
      // An image, a file or a divider has no text to merge into. The rest of
      // the last line takes its place.
      final rest = lastDelta == null
          ? [paragraphNode()]
          : _restOf(last, selection.endIndex, following);
      transaction.insertNodes(
        first.path,
        lastDelta == null ? [...rest, ...following] : rest,
      );
      transaction.deleteNodes(nodes);

      return Position(path: first.path);
    }

    if (lastDelta == null) {
      transaction.deleteText(
        first,
        selection.startIndex,
        firstDelta.length - selection.startIndex,
      );
    } else {
      transaction.mergeText(
        first,
        last,
        leftOffset: selection.startIndex,
        rightOffset: selection.endIndex,
      );
    }
    transaction.insertNodes(
      indentableBlockTypes.contains(first.type)
          ? first.path + [0]
          : first.path.next,
      [if (lastDelta != null) ...last.children, ...following],
    );
    transaction.deleteNodes(nodes.skip(1));

    return selection.start;
  }

  /// The text of [line] after [offset], with the lines nested under it and the
  /// [following] ones.
  List<Node> _restOf(Node line, int offset, List<Node> following) {
    final nested = indentableBlockTypes.contains(line.type);
    final below = [...line.children, ...following];

    return [
      line.copyWith(
        attributes: {
          ...line.attributes,
          blockComponentDelta: line.delta!.slice(offset).toJson(),
        },
        children: [
          if (nested)
            for (final node in below) node.deepCopy(),
        ],
      ),
      if (!nested) ...below,
    ];
  }

  /// The lines below the selection that the deletion would take along: the
  /// siblings that follow the last node or one of its removed ancestors.
  List<Node> _linesAfterSelection(List<Node> nodes) {
    final removed = nodes.toSet();
    if (nodes.first.delta != null) removed.remove(nodes.first);
    final following = <Node>[];
    var node = nodes.last;
    for (var parent = node.parent;
        parent != null && removed.contains(parent);
        parent = node.parent) {
      following.addAll(parent.children.skip(node.path.last + 1));
      node = parent;
    }

    return following;
  }

  /// Deletes a selection with one or both ends inside a table that stays. The
  /// table keeps its cells and loses only the selected text.
  Position _deleteAroundTables(
    Transaction transaction,
    List<Node> nodes,
    Selection selection,
    Set<Node> tables,
  ) {
    final first = nodes.first;
    final last = nodes.last;
    final removed = <Node>[];
    for (final node in nodes) {
      if (tables.contains(node)) continue;
      final inCell = tables.any((table) => table.isParentOf(node));
      final delta = node.delta;
      final stays = inCell ||
          (node == first && delta != null) ||
          (node == last && delta != null && !removed.contains(node.parent));
      if (!stays) {
        removed.add(node);
        continue;
      }
      if (delta == null) continue;
      final start = node == first ? selection.startIndex : 0;
      final end = node == last ? selection.endIndex : delta.length;
      if (end > start) transaction.deleteText(node, start, end - start);
    }

    if (removed.contains(last)) {
      // The last line hangs off a removed one, so its rest follows the table.
      final following = _linesAfterSelection(nodes);
      transaction.insertNodes(tables.last.path.next, [
        if (last.delta == null)
          ...following
        else
          ..._restOf(last, selection.endIndex, following),
      ]);
    }
    if (removed.contains(first)) {
      transaction.insertNode(first.path, paragraphNode());
    }
    transaction.deleteNodes(removed);
    if (tables.contains(first)) return Position(path: last.path);

    return first.delta == null ? Position(path: first.path) : selection.start;
  }

  /// move the cursor forward.
  ///
  /// Don't hardcode the logic here.
  /// For example,
  ///   final position = node.selectable?.moveForward(selection.startIndex);
  ///   if (position == null) { ... // move to the previous node}
  ///   else { ... // move to the position }
  void moveCursorForward([
    SelectionMoveRange range = SelectionMoveRange.character,
  ]) {
    moveCursor(SelectionMoveDirection.forward, range);
  }

  /// move the cursor backward.
  void moveCursorBackward(SelectionMoveRange range) {
    moveCursor(SelectionMoveDirection.backward, range);
  }

  void moveCursor(
    SelectionMoveDirection direction, [
    SelectionMoveRange range = SelectionMoveRange.character,
  ]) {
    final selection = this.selection?.normalized;
    if (selection == null) {
      return;
    }

    // If the selection is not collapsed, then we want to collapse the selection
    if (!selection.isCollapsed && range != SelectionMoveRange.line) {
      // move the cursor to the start or end of the selection
      this.selection = selection.collapse(
        atStart: direction == SelectionMoveDirection.forward,
      );

      return;
    }

    final node = getNodeAtPath(selection.start.path);
    if (node == null) {
      return;
    }

    // Originally, I want to make this function as pure as possible,
    //  but I have to import the selectable here to compute the selection.
    final start = node.selectable?.start();
    final end = node.selectable?.end();
    final offset = direction == SelectionMoveDirection.forward
        ? selection.startIndex
        : selection.endIndex;
    {
      // the cursor is at the start of the node
      // move the cursor to the end of the previous node
      if (direction == SelectionMoveDirection.forward &&
          start != null &&
          start.offset >= offset) {
        final previousEnd = node
            .previousNodeWhere((element) => element.selectable != null)
            ?.selectable
            ?.end();
        if (previousEnd != null) {
          updateSelectionWithReason(
            Selection.collapsed(previousEnd),
            reason: SelectionUpdateReason.uiEvent,
          );
        }

        return;
      }
      // the cursor is at the end of the node
      // move the cursor to the start of the next node
      else if (direction == SelectionMoveDirection.backward &&
          end != null &&
          end.offset <= offset) {
        final nextStart = node
            .nextNodeWhere((element) => element.selectable != null)
            ?.selectable
            ?.start();
        if (nextStart != null) {
          updateSelectionWithReason(
            Selection.collapsed(nextStart),
            reason: SelectionUpdateReason.uiEvent,
          );
        }

        return;
      }
    }

    final delta = node.delta;
    switch (range) {
      case SelectionMoveRange.character:
        if (delta != null) {
          // move the cursor to the left or right by one character
          updateSelectionWithReason(
            Selection.collapsed(
              selection.start.copyWith(
                offset: direction == SelectionMoveDirection.forward
                    ? delta.prevRunePosition(offset)
                    : delta.nextRunePosition(offset),
              ),
            ),
            reason: SelectionUpdateReason.uiEvent,
          );
        } else {
          throw UnimplementedError();
        }
        break;

      case SelectionMoveRange.word:
        final delta = node.delta;
        if (delta != null) {
          final position = direction == SelectionMoveDirection.forward
              ? Position(
                  path: node.path,
                  offset: delta.prevRunePosition(offset),
                )
              : selection.start;
          // move the cursor to the left or right by one line
          final wordSelection =
              node.selectable?.getWordBoundaryInPosition(position);
          if (wordSelection != null) {
            updateSelectionWithReason(
              Selection.collapsed(
                direction == SelectionMoveDirection.forward
                    ? wordSelection.start
                    : wordSelection.end,
              ),
              reason: SelectionUpdateReason.uiEvent,
            );
          }
        } else {
          throw UnimplementedError();
        }

        break;

      case SelectionMoveRange.line:
        if (delta != null) {
          // move the cursor to the left or right by one line
          updateSelectionWithReason(
            Selection.collapsed(
              selection.start.copyWith(
                offset: direction == SelectionMoveDirection.forward
                    ? 0
                    : delta.length,
              ),
            ),
            reason: SelectionUpdateReason.uiEvent,
          );
        } else {
          throw UnimplementedError();
        }
        break;

      default:
        throw UnimplementedError();
    }
  }
}
