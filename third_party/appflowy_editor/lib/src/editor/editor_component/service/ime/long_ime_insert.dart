import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/services.dart';

Transaction? longImeInsert(
  EditorState editorState,
  Node node, {
  required String text,
  required TextRange replacedRange,
  required TextSelection selection,
  required TextRange composing,
  bool isInsertion = false,
}) {
  // The IME reports paste as a text update. Keep composing text, short updates,
  // and structured blocks in their original text input path.
  if (!editorState.splitLongImeInsertions ||
      !composing.isCollapsed ||
      !selection.isCollapsed ||
      selection.extentOffset != replacedRange.start + text.length ||
      text.length < 4096 ||
      !text.contains('\n') ||
      text.contains('\r') ||
      node.type != ParagraphBlockKeys.type ||
      node.parent != editorState.document.root ||
      node.children.isNotEmpty ||
      node.attributes.keys.any((key) => key != ParagraphBlockKeys.delta)) {
    return null;
  }

  final delta = node.delta;
  if (delta == null ||
      !replacedRange.isValid ||
      replacedRange.end > delta.length) {
    return null;
  }

  final lines = text.split('\n');
  final start = replacedRange.start;
  final end = replacedRange.end;
  final style = isInsertion
      ? {
          if (editorState.sliceUpcomingAttributes)
            ...?delta.sliceAttributes(start),
          ...editorState.toggledStyle,
        }
      : delta.sliceAttributes(start) ??
          delta.slice(start, end).firstOrNull?.attributes;
  final nodes = <Node>[];
  for (var index = 1; index < lines.length; index++) {
    final line = Delta()..insert(lines[index], attributes: style);
    if (index == lines.length - 1) {
      line.addAll(delta.slice(end));
    }
    nodes.add(paragraphNode(delta: line));
  }

  final path = node.path;
  return editorState.transaction
    ..replaceText(node, start, delta.length - start, lines.first,
        attributes: style ?? {})
    ..insertNodes(path.next, nodes, deepCopy: false)
    ..afterSelection = Selection.collapsed(
      Position(path: [path.first + nodes.length], offset: lines.last.length),
    )
    ..reason = SelectionUpdateReason.multilineInsert;
}
