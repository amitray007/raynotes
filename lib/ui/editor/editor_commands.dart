import 'package:appflowy_editor/appflowy_editor.dart';

/// Paragraph styles from the Notes format panel.
enum BlockStyle {
  title('Title', 1),
  heading('Heading', 2),
  subheading('Subheading', 3),
  body('Body', null),
  monostyled('Monostyled', null);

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

/// Heading attribute: the lines under this heading are folded away.
const collapsedKey = 'collapsed';

/// True when a collapsed heading above folds [node] away. A heading's
/// section runs to the next heading of the same or a higher level, so a
/// collapsed Heading also folds the Subheadings under it. Only top-level
/// lines fold; nested lines move with their parent.
bool isHiddenByCollapse(Node node) {
  if (node.parent?.type != PageBlockKeys.type) return false;
  var bound = node.type == HeadingBlockKeys.type ? _level(node) : 99;
  for (var prev = node.previous; prev != null; prev = prev.previous) {
    if (prev.type != HeadingBlockKeys.type) continue;
    final level = _level(prev);
    if (level >= bound) continue;
    if (prev.attributes[collapsedKey] == true) return true;
    bound = level;
  }
  return false;
}

int _level(Node heading) => heading.attributes[HeadingBlockKeys.level] as int? ?? 1;

/// Folds or unfolds the section under [heading]. A caret inside the section
/// moves to the end of the heading so it is not left out of sight.
Future<void> toggleCollapsed(EditorState state, Node heading) async {
  final collapse = heading.attributes[collapsedKey] != true;
  final transaction = state.transaction..updateNode(heading, {collapsedKey: collapse});
  final selection = state.selection;
  final caretInside =
      selection != null &&
      collapse &&
      selection.end.path.isNotEmpty &&
      selection.end.path.first > heading.path.first &&
      _inSection(heading, selection.end.path.first);
  transaction.afterSelection = caretInside
      ? Selection.collapsed(Position(path: heading.path, offset: heading.delta?.length ?? 0))
      : selection;
  await state.apply(transaction);
}

bool _inSection(Node heading, int index) {
  final level = _level(heading);
  for (var next = heading.next; next != null; next = next.next) {
    if (next.type == HeadingBlockKeys.type && _level(next) <= level) return false;
    if (next.path.first == index) return true;
  }
  return false;
}

/// Paragraph attribute for the Monostyled style.
const monostyledKey = 'monostyled';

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
  if (node.type != ParagraphBlockKeys.type) return null;
  return node.attributes[monostyledKey] == true ? BlockStyle.monostyled : BlockStyle.body;
}

Future<void> applyBlockStyle(EditorState state, BlockStyle style) => _convert(
  state,
  (node) => switch (style) {
    BlockStyle.monostyled => (ParagraphBlockKeys.type, const {monostyledKey: true}),
    BlockStyle.body => (ParagraphBlockKeys.type, const {}),
    _ => (HeadingBlockKeys.type, {HeadingBlockKeys.level: style.level}),
  },
);

const _noteLinkPrefix = 'raynotes:note/';

/// The address of a link to another note.
String noteLink(String noteId) => '$_noteLinkPrefix$noteId';

/// The note a link points to, or null for a web address.
String? noteIdFromLink(String href) =>
    href.startsWith(_noteLinkPrefix) ? href.substring(_noteLinkPrefix.length) : null;

/// Typing `>>` opens the note link picker, as in Notes. The first `>` is
/// removed and the second is not typed.
CharacterShortcutEvent quickNoteLinkEvent(void Function() openPicker) => CharacterShortcutEvent(
  key: 'link to a note with >>',
  character: '>',
  handler: (state) async {
    final selection = state.selection;
    if (selection == null || !selection.isCollapsed) return false;
    final node = state.getNodeAtPath(selection.end.path);
    final offset = selection.end.offset;
    final text = node?.delta?.toPlainText();
    if (text == null || offset == 0 || text[offset - 1] != '>') return false;
    await state.apply(state.transaction..deleteText(node!, offset - 1, 1));
    openPicker();
    return true;
  },
);

/// Adds https:// when the address has no scheme, as Notes does.
String normalizeUrl(String raw) {
  final url = raw.trim();
  if (url.isEmpty || RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(url)) return url;
  return 'https://$url';
}

/// The link on the selected text, when it all has the same one.
String? linkAt(EditorState state, Selection selection) {
  final nodes = state.getNodesInSelection(selection);
  String? found;
  for (final node in nodes) {
    final delta = node.delta;
    if (delta == null) continue;
    final range = selection.normalized;
    final start = node.path.equals(range.start.path) ? range.start.offset : 0;
    final end = node.path.equals(range.end.path) ? range.end.offset : delta.length;
    var offset = 0;
    for (final op in delta.whereType<TextInsert>()) {
      final opEnd = offset + op.length;
      if (opEnd > start && offset < end) {
        final href = op.attributes?[AppFlowyRichTextKeys.href] as String?;
        if (href == null || (found != null && found != href)) return null;
        found = href;
      }
      offset = opEnd;
    }
  }
  return found;
}

/// Links the selected text to [url]. With nothing selected, [name] (or the
/// address) is inserted as linked text. On one line, a new [name] replaces
/// the selected text.
Future<void> setLink(
  EditorState state,
  Selection selection, {
  required String name,
  required String url,
}) async {
  final href = normalizeUrl(url);
  if (href.isEmpty) return;
  final range = selection.normalized;
  final node = state.getNodeAtPath(range.start.path);
  if (selection.isCollapsed || (selection.isSingle && name.isNotEmpty)) {
    if (node?.delta == null) return;
    final text = name.isNotEmpty ? name : href;
    final transaction = state.transaction;
    if (selection.isCollapsed) {
      transaction.insertText(
        node!,
        range.startIndex,
        text,
        attributes: {AppFlowyRichTextKeys.href: href},
      );
    } else {
      transaction.replaceText(
        node!,
        range.startIndex,
        range.length,
        text,
        attributes: {AppFlowyRichTextKeys.href: href},
      );
    }
    transaction.afterSelection = Selection.collapsed(
      Position(path: node.path, offset: range.startIndex + text.length),
    );
    await state.apply(transaction);
    return;
  }
  await state.formatDelta(selection, {AppFlowyRichTextKeys.href: href});
}

Future<void> removeLink(EditorState state, Selection selection) =>
    state.formatDelta(selection, {AppFlowyRichTextKeys.href: null});

/// Turns the selected lines into a checklist, or back into text when they
/// already are one.
Future<void> toggleChecklist(EditorState state) =>
    _toggleType(state, TodoListBlockKeys.type, extra: const {TodoListBlockKeys.checked: false});

/// Ticks the selected checklist items, or unticks them when all are ticked.
Future<void> toggleChecked(EditorState state) async {
  final items = _selectedNodes(state).where((n) => n.type == TodoListBlockKeys.type).toList();
  if (items.isEmpty) return;
  final allChecked = items.every((n) => n.attributes[TodoListBlockKeys.checked] == true);
  final transaction = state.transaction;
  for (final item in items) {
    transaction.updateNode(item, {TodoListBlockKeys.checked: !allChecked});
  }
  transaction.afterSelection = state.selection;
  await state.apply(transaction);
}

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
