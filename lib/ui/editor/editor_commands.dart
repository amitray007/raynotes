import 'package:appflowy_editor/appflowy_editor.dart';

/// Paragraph styles from the Notes format panel.
enum BlockStyle {
  title('Title', 1),
  heading('Heading', 2),
  subheading('Subheading', 3),
  body('Body', null);

  const BlockStyle(this.label, this.level);

  final String label;
  final int? level;
}

/// Inline marks from the format panel.
enum TextMark {
  bold('bold'),
  italic('italic'),
  underline('underline'),
  strikethrough('strikethrough');

  const TextMark(this.key);

  final String key;
}

const highlightColor = '0x66FFD60A';

Node? currentNode(EditorState state) {
  final selection = state.selection;
  if (selection == null) return null;
  return state.getNodeAtPath(selection.start.path);
}

BlockStyle? blockStyleOf(Node? node) {
  if (node == null) return null;
  if (node.type == HeadingBlockKeys.type) {
    final level = node.attributes[HeadingBlockKeys.level] as int?;
    return BlockStyle.values.firstWhere(
      (s) => s.level == level,
      orElse: () => BlockStyle.subheading,
    );
  }
  return node.type == ParagraphBlockKeys.type ? BlockStyle.body : null;
}

Future<void> applyBlockStyle(EditorState state, BlockStyle style) => _convert(
  state,
  (node) => style.level == null
      ? (ParagraphBlockKeys.type, const {})
      : (HeadingBlockKeys.type, {HeadingBlockKeys.level: style.level}),
);

/// Turns the selected lines into a checklist, or back into text when they
/// already are one.
Future<void> toggleChecklist(EditorState state) =>
    _toggleType(state, TodoListBlockKeys.type, extra: const {TodoListBlockKeys.checked: false});

Future<void> toggleBulletedList(EditorState state) =>
    _toggleType(state, BulletedListBlockKeys.type);

Future<void> toggleNumberedList(EditorState state) =>
    _toggleType(state, NumberedListBlockKeys.type);

Future<void> toggleQuote(EditorState state) => _toggleType(state, QuoteBlockKeys.type);

Future<void> toggleMark(EditorState state, TextMark mark) => state.toggleAttribute(mark.key);

bool isMarkActive(EditorState state, TextMark mark) => _allHaveAttribute(state, mark.key, true);

Future<void> toggleHighlight(EditorState state) async {
  final selection = state.selection;
  if (selection == null || selection.isCollapsed) return;
  final active = _allHaveAttribute(state, AppFlowyRichTextKeys.backgroundColor, highlightColor);
  await state.formatDelta(selection, {
    AppFlowyRichTextKeys.backgroundColor: active ? null : highlightColor,
  });
}

void indent(EditorState state) => indentCommand.execute(state);

void outdent(EditorState state) => outdentCommand.execute(state);

Future<void> insertDivider(EditorState state) async {
  final selection = state.selection;
  if (selection == null) return;
  final path = selection.end.path;
  final transaction = state.transaction
    ..insertNodes(path.next, [dividerNode(), paragraphNode()])
    ..afterSelection = Selection.collapsed(Position(path: path.next.next));
  await state.apply(transaction);
}

/// Inserts a photo (base64 JPEG or PNG) below the current line.
Future<void> insertImage(EditorState state, String base64) async {
  final selection = state.selection;
  final path = selection?.end.path ?? [state.document.root.children.length - 1];
  final transaction = state.transaction
    ..insertNodes(path.next, [imageNode(url: base64), paragraphNode()])
    ..afterSelection = Selection.collapsed(Position(path: path.next.next));
  await state.apply(transaction);
}

Future<void> insertTable(EditorState state) async {
  final selection = state.selection;
  if (selection == null) return;
  final current = state.getNodeAtPath(selection.end.path);
  if (current == null) return;
  final table = TableNode.fromList([
    ['', ''],
    ['', ''],
  ]);
  final transaction = state.transaction;
  final emptyLine = current.delta != null && current.delta!.isEmpty;
  final at = emptyLine ? selection.end.path : selection.end.path.next;
  transaction.insertNode(at, table.node);
  if (emptyLine) transaction.deleteNode(current);
  transaction.insertNode(at.next, paragraphNode());
  transaction.afterSelection = Selection.collapsed(Position(path: at + [0, 0]));
  await state.apply(transaction);
}

Future<void> _toggleType(EditorState state, String type, {Map<String, Object?> extra = const {}}) {
  final nodes = _selectedNodes(state);
  final allOfType = nodes.isNotEmpty && nodes.every((n) => n.type == type);
  return _convert(state, (_) => allOfType ? (ParagraphBlockKeys.type, const {}) : (type, extra));
}

Future<void> _convert(
  EditorState state,
  (String, Map<String, Object?>) Function(Node node) target,
) async {
  final selection = state.selection;
  if (selection == null) return;
  await state.formatNode(selection, (node) {
    final (type, attributes) = target(node);
    return node.copyWith(
      type: type,
      attributes: {...attributes, ParagraphBlockKeys.delta: (node.delta ?? Delta()).toJson()},
    );
  });
}

List<Node> _selectedNodes(EditorState state) {
  final selection = state.selection;
  return selection == null ? const [] : state.getNodesInSelection(selection);
}

bool _allHaveAttribute(EditorState state, String key, Object value) {
  final selection = state.selection;
  if (selection == null) return false;
  if (selection.isCollapsed) return state.toggledStyle[key] == value;
  return state
      .getNodesInSelection(selection)
      .allSatisfyInSelection(
        selection,
        (delta) => delta.everyAttributes((attributes) => attributes[key] == value),
      );
}
