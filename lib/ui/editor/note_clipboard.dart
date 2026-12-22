import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// The last text copied from a note, with the lines it came from. A paste of
/// the same text puts the lines back with their lists and text styles.
({String text, List<Map<String, Object>> lines})? _copied;

final _url = RegExp(r'https?://[^\s<>"]*[^\s<>".,;:!?)\]]');

bool _isText(Node node) =>
    node.type == DividerBlockKeys.type || (node.delta != null && node.children.every(_isText));

/// Copies the selected text. Does nothing at a caret.
Future<void> copySelection(EditorState editor) async {
  final selection = editor.selection?.normalized;
  if (selection == null || selection.isCollapsed) return;
  final text = editor.getTextInSelection(selection).join('\n');
  final nodes = editor.getSelectedNodes(selection: selection);
  // Tables and attachments paste as text only: their data belongs to the note.
  _copied = nodes.every(_isText)
      ? (text: text, lines: [for (final node in nodes) node.toJson()])
      : null;
  await Clipboard.setData(ClipboardData(text: text));
}

Future<void> cutSelection(EditorState editor) async {
  final selection = editor.selection?.normalized;
  if (selection == null || selection.isCollapsed) return;
  await copySelection(editor);
  await editor.deleteSelection(selection);
}

/// Replaces the selection with the clipboard text.
Future<void> pasteClipboard(EditorState editor) async {
  final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.replaceAll('\r', '');
  if (text == null || text.isEmpty) return;
  final start = await editor.deleteSelectionIfNeeded();
  final target = start == null ? null : editor.getNodeAtPath(start.start.path);
  final targetText = target?.delta;
  if (target == null || targetText == null) return;

  final copied = _copied;
  final List<Node> lines;
  if (copied != null && copied.text == text) {
    lines = [for (final line in copied.lines) Node.fromJson(line)];
  } else {
    final isList = const {
      BulletedListBlockKeys.type,
      NumberedListBlockKeys.type,
      TodoListBlockKeys.type,
    }.contains(target.type);
    final plain = text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
    lines = [
      for (final line in plain.split('\n'))
        isList ? _like(target, _linked(line)) : paragraphNode(delta: _linked(line)),
    ];
  }
  // The text after the caret, and the caret, need a line to land on.
  if (lines.last.delta == null) lines.add(paragraphNode());
  if (lines.first.delta == null) lines.insert(0, paragraphNode());
  if (lines.length == 1) {
    await editor.pasteSingleLineNode(lines.single);
    _revealCaret(editor);
    return;
  }
  // Text already on the line keeps its style; the paste continues from it.
  if (targetText.isNotEmpty) {
    lines.first = _like(target, lines.first.delta!, children: lines.first.children);
  }
  await editor.pasteMultiLineNodes(lines);
  _revealCaret(editor);
}

/// The editor scrolls to the caret before every new line has a layout, so a
/// long paste would leave the caret behind the keyboard. Checks the caret again
/// one frame after that scroll, when its position is current.
void _revealCaret(EditorState editor) {
  final caret = editor.selection;
  void nextFrame(VoidCallback run) => WidgetsBinding.instance
    ..addPostFrameCallback((_) => run())
    ..ensureVisualUpdate();
  nextFrame(
    () => nextFrame(() {
      if (caret == null || editor.isDisposed || editor.selection != caret) return;
      final rect = editor.selectionRects().lastOrNull;
      if (rect == null) return;
      editor.autoScroller?.revealCaret(rect.centerRight, edgeOffset: editor.autoScrollEdgeOffset);
    }),
  );
}

/// A line in the style of [node]. A new checklist item starts unchecked.
Node _like(Node node, Delta delta, {Iterable<Node> children = const []}) => Node(
  type: node.type,
  attributes: {
    ...node.attributes,
    if (node.type == TodoListBlockKeys.type) TodoListBlockKeys.checked: false,
    blockComponentDelta: delta.toJson(),
  },
  children: [for (final child in children) child.deepCopy()],
);

Delta _linked(String line) {
  final delta = Delta();
  var end = 0;
  for (final match in _url.allMatches(line)) {
    if (match.start > end) delta.insert(line.substring(end, match.start));
    delta.insert(match[0]!, attributes: {AppFlowyRichTextKeys.href: match[0]!});
    end = match.end;
  }
  if (end < line.length) delta.insert(line.substring(end));
  return delta;
}
