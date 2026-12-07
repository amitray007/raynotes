import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_editor/src/editor/block_component/base_component/selection/selection_area_painter.dart';
import 'package:appflowy_editor/src/editor/editor_component/service/selection/mobile_selection_service.dart';
import 'package:appflowy_editor/src/render/selection/cursor.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

final _deepEqual = const DeepCollectionEquality().equals;

enum BlockSelectionType {
  cursor,
  selection,
  block,
}

/// [BlockSelectionArea] is a widget that renders the selection area or the cursor of a block.
class BlockSelectionArea extends StatefulWidget {
  const BlockSelectionArea({
    super.key,
    required this.node,
    required this.delegate,
    required this.listenable,
    required this.cursorColor,
    required this.selectionColor,
    required this.blockColor,
    this.supportTypes = const [
      BlockSelectionType.cursor,
      BlockSelectionType.selection,
    ],
  });

  // get the cursor rect or selection rects from the delegate
  final SelectableMixin delegate;

  // get the selection from the listenable
  final ValueListenable<Selection?> listenable;

  // the color of the cursor
  final Color cursorColor;

  // the color of the selection
  final Color selectionColor;

  final Color blockColor;

  // the node of the block
  final Node node;

  final List<BlockSelectionType> supportTypes;

  @override
  State<BlockSelectionArea> createState() => _BlockSelectionAreaState();
}

class _BlockSelectionAreaState extends State<BlockSelectionArea> {
  // We need to keep the key to refresh the cursor status when typing continuously.
  late GlobalKey cursorKey = GlobalKey(
    debugLabel: 'cursor_${widget.node.path}',
  );

  // keep the previous cursor rect to avoid unnecessary rebuild
  Rect? prevCursorRect;
  // keep the previous selection rects to avoid unnecessary rebuild
  List<Rect>? prevSelectionRects;
  // keep the block selection rect to avoid unnecessary rebuild
  Rect? prevBlockRect;

  Selection? _selection;
  bool _geometryQueued = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_onSelectionChanged);
    _readSelection();
  }

  @override
  void didUpdateWidget(covariant BlockSelectionArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_onSelectionChanged);
      widget.listenable.addListener(_onSelectionChanged);
    }
    _readSelection();
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_onSelectionChanged);
    super.dispose();
  }

  void _onSelectionChanged() {
    final wasSelected = _selection != null;
    _readSelection();
    if (wasSelected || _selection != null) setState(() {});
  }

  void _readSelection() {
    final selection = widget.listenable.value;
    // A path lookup by index is cheaper than searching siblings to compute
    // each mounted block's path on every caret movement.
    if (selection != null &&
        (selection.isCollapsed
            ? identical(
                context.read<EditorState>().getNodeAtPath(selection.start.path),
                widget.node,
              )
            : widget.node.path.inSelection(selection))) {
      _selection = selection.normalized;
      _queueGeometry();
    } else if (_selection != null) {
      _selection = null;
      prevBlockRect = null;
      prevCursorRect = null;
      prevSelectionRects = null;
    }
  }

  void _queueGeometry() {
    if (_geometryQueued) return;
    _geometryQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _geometryQueued = false;
      if (!mounted || _selection == null) return;
      _updateSelectionIfNeeded();
      _queueGeometry();
    });
  }

  @override
  Widget build(BuildContext context) {
    const empty = SizedBox.shrink();
    final selection = _selection;
    if (selection == null) return empty;

    final editorState = context.read<EditorState>();
    if (editorState.selectionType == SelectionType.block) {
      if (!widget.supportTypes.contains(BlockSelectionType.block) ||
          !widget.node.path.inSelection(selection, isSameDepth: true) ||
          prevBlockRect == null) {
        return empty;
      }
      final builder = editorState.service.rendererService.blockComponentBuilder(widget.node.type);
      final padding = builder?.configuration.blockSelectionAreaMargin(widget.node);
      return Positioned.fromRect(
        rect: prevBlockRect!,
        child: Container(
          margin: padding,
          decoration: BoxDecoration(
            color: widget.blockColor,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      );
    }

    if (selection.isCollapsed) {
      if (!widget.supportTypes.contains(BlockSelectionType.cursor) || prevCursorRect == null) {
        return empty;
      }
      final dragMode = editorState.selectionExtraInfo?[selectionDragModeKey];
      final shouldBlink =
          widget.delegate.shouldCursorBlink && dragMode != MobileSelectionDragMode.cursor;
      cursorKey.currentState?.unwrapOrNull<CursorState>()?.show();
      return Cursor(
        key: cursorKey,
        rect: prevCursorRect!,
        shouldBlink: shouldBlink,
        cursorStyle: widget.delegate.cursorStyle,
        color: widget.cursorColor,
      );
    }

    final rects = prevSelectionRects;
    if (!widget.supportTypes.contains(BlockSelectionType.selection) ||
        rects == null ||
        rects.isEmpty ||
        (rects.length == 1 && rects.first.width == 0)) {
      return empty;
    }
    final radius = editorState.selectionExtraInfo is Map
        ? (editorState.selectionExtraInfo![selectionExtraInfoSelectionRadius] as double?) ?? 0.0
        : 0.0;
    return SelectionAreaPaint(
      rects: rects,
      selectionColor: widget.selectionColor,
      radius: radius,
    );
  }

  void _updateSelectionIfNeeded() {
    final selection = _selection!;
    final editorState = context.read<EditorState>();
    Rect? blockRect;
    Rect? cursorRect;
    List<Rect>? selectionRects;
    if (editorState.selectionType == SelectionType.block) {
      if (widget.supportTypes.contains(BlockSelectionType.block) &&
          widget.node.path.inSelection(selection, isSameDepth: true)) {
        blockRect = widget.delegate.getBlockRect();
      }
    } else if (selection.isCollapsed) {
      if (widget.supportTypes.contains(BlockSelectionType.cursor)) {
        cursorRect = widget.delegate.getCursorRectInPosition(selection.start);
      }
    } else if (widget.supportTypes.contains(BlockSelectionType.selection)) {
      selectionRects = widget.delegate.getRectsInSelection(selection);
    }

    if (blockRect == prevBlockRect &&
        cursorRect == prevCursorRect &&
        _deepEqual(selectionRects, prevSelectionRects)) {
      return;
    }
    setState(() {
      prevBlockRect = blockRect;
      prevCursorRect = cursorRect;
      prevSelectionRects = selectionRects;
    });
  }
}
