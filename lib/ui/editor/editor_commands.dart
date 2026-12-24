import 'package:appflowy_editor/appflowy_editor.dart';

import '../../l10n/strings.dart';

/// Paragraph styles from the Notes format panel.
enum BlockStyle {
  title(1),
  heading(2),
  subheading(3),
  body(null),
  monostyled(null);

  const BlockStyle(this.level);

  final int? level;

  String label(AppLocalizations strings) => switch (this) {
    title => strings.title,
    heading => strings.heading,
    subheading => strings.subheading,
    body => strings.body,
    monostyled => strings.monostyled,
  };
}

/// Inline marks from the format panel.
enum TextMark {
  bold('bold'),
  italic('italic'),
  underline('underline'),
  strikethrough('strikethrough');

  const TextMark(this.key);

  final String key;

  String label(AppLocalizations strings) => switch (this) {
    bold => strings.bold,
    italic => strings.italic,
    underline => strings.underline,
    strikethrough => strings.strikethrough,
  };
}

/// Block styles in the list menu of the keyboard bar.
enum ListStyle {
  bulleted,
  dashed,
  numbered,
  quote,
  monostyled,
  divider;

  String label(AppLocalizations strings) => switch (this) {
    bulleted => strings.bulleted,
    dashed => strings.dashed,
    numbered => strings.numbered,
    quote => strings.blockQuote,
    monostyled => strings.monostyled,
    divider => strings.divider,
  };
}

/// A bulleted line drawn with an en dash instead of a bullet.
const dashedKey = 'dashed';

/// The list style of [node], or null for a line that has none.
ListStyle? listStyleOf(Node? node) {
  if (node == null) return null;
  return switch (node.type) {
    BulletedListBlockKeys.type =>
      node.attributes[dashedKey] == true ? ListStyle.dashed : ListStyle.bulleted,
    NumberedListBlockKeys.type => ListStyle.numbered,
    QuoteBlockKeys.type => ListStyle.quote,
    ParagraphBlockKeys.type when node.attributes[monostyledKey] == true => ListStyle.monostyled,
    _ => null,
  };
}

/// Applies [style] to the selected lines. Choosing the style they all have
/// turns them back into text. A divider is inserted below the line.
Future<void> applyListStyle(EditorState state, ListStyle style) {
  if (style == ListStyle.divider) return insertDivider(state);
  final nodes = _styledLines(state);
  final same = nodes.isNotEmpty && nodes.every((n) => listStyleOf(n) == style);
  return _convert(
    state,
    (_) => same
        ? (ParagraphBlockKeys.type, const {})
        : switch (style) {
            ListStyle.bulleted => (BulletedListBlockKeys.type, const {}),
            ListStyle.dashed => (BulletedListBlockKeys.type, const {dashedKey: true}),
            ListStyle.numbered => (NumberedListBlockKeys.type, const {}),
            ListStyle.quote => (QuoteBlockKeys.type, const {}),
            _ => (ParagraphBlockKeys.type, const {monostyledKey: true}),
          },
  );
}

/// A text color of the format panel. [light] is what the note stores; [dark]
/// is drawn instead on a dark background. The default color has neither.
enum TextColorOption {
  defaultColor(null, null),
  pinkColor('0xFFFF2D55', '0xFFFF6482'),
  purpleColor('0xFFAF52DE', '0xFFBF5AF2'),
  orangeColor('0xFFFF9500', '0xFFFF9F0A'),
  mintColor('0xFF00A99D', '0xFF63E6E2'),
  blueColor('0xFF007AFF', '0xFF0A84FF');

  const TextColorOption(this.light, this.dark);

  final String? light;
  final String? dark;

  String label(AppLocalizations strings) => switch (this) {
    defaultColor => strings.defaultColor,
    pinkColor => strings.pink,
    purpleColor => strings.purple,
    orangeColor => strings.orange,
    mintColor => strings.mint,
    blueColor => strings.blue,
  };
}

const textColors = TextColorOption.values;

/// Colors the selected text, or the next typed text. The default color
/// removes the attribute.
Future<void> applyTextColor(EditorState state, TextColorOption option) async {
  final selection = state.selection;
  if (selection == null) return;
  final key = AppFlowyRichTextKeys.textColor;
  if (selection.isCollapsed) {
    state.updateToggledStyle(key, option.light);
    return;
  }
  await state.formatDelta(selection, {key: option.light});
}

/// True when all selected text has [option]'s color; the default color is
/// active when none of the others is.
bool isTextColorActive(EditorState state, TextColorOption option) {
  if (option.light != null) {
    return _allHaveAttribute(state, AppFlowyRichTextKeys.textColor, option.light!);
  }
  return textColors.every((o) => o.light == null || !isTextColorActive(state, o));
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

/// Moves a just-ticked checklist item, with its nested lines, below the
/// unticked items that follow it in its run. The caret keeps its place in the text.
Future<void> sinkCheckedItem(EditorState state, Node item) async {
  final parent = item.parent;
  if (parent == null || item.attributes[TodoListBlockKeys.checked] != true) return;
  final siblings = parent.children.toList();
  final from = siblings.indexOf(item);
  var to = from;
  for (var i = from + 1; i < siblings.length && siblings[i].type == TodoListBlockKeys.type; i++) {
    if (siblings[i].attributes[TodoListBlockKeys.checked] != true) to = i;
  }
  if (to == from) return;
  final target = [...item.path.sublist(0, item.path.length - 1), to];
  final selection = state.selection;
  final transaction = state.transaction
    ..deleteNode(item)
    ..insertNode(Path.from(target).next, item.copyWith());
  transaction.afterSelection = selection == null ? null : _followMove(selection, item.path, target);
  await state.apply(transaction);
}

/// [selection] after the node at [from] moved to [to], among the same siblings.
Selection _followMove(Selection selection, Path from, Path to) {
  Position follow(Position position) {
    final depth = from.length;
    final path = position.path;
    if (path.length < depth || !_sameParent(path, from)) return position;
    final index = path[depth - 1];
    final moved = index == from.last
        ? to.last
        : index > from.last && index <= to.last
        ? index - 1
        : index;
    return Position(
      path: [...path.sublist(0, depth - 1), moved, ...path.sublist(depth)],
      offset: position.offset,
    );
  }

  return Selection(start: follow(selection.start), end: follow(selection.end));
}

bool _sameParent(Path path, Path sibling) {
  for (var i = 0; i < sibling.length - 1; i++) {
    if (path[i] != sibling[i]) return false;
  }
  return true;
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

/// Inserts a photo below the current line.
Future<void> insertImage(EditorState state, String photo) =>
    insertMediaBlock(state, imageNode(url: photo));

Future<void> insertMediaBlock(EditorState state, Node media) async {
  final line = state.selection?.end.path.firstOrNull;
  final path = [line ?? state.document.root.children.length - 1];
  final transaction = state.transaction
    ..insertNodes(path.next, [media, paragraphNode()])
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
  final lines = _styledLines(state);
  final allOfType = lines.isNotEmpty && lines.every((n) => n.type == type);
  return _convert(state, (_) => allOfType ? (ParagraphBlockKeys.type, const {}) : (type, extra));
}

Future<void> _convert(
  EditorState state,
  (String, Map<String, Object?>) Function(Node node) target,
) async {
  final lines = _styledLines(state);
  if (lines.isEmpty) return;
  final transaction = state.transaction;
  for (final line in lines) {
    final (type, attributes) = target(line);
    transaction.updateNodeType(line, type, {
      ...attributes,
      ParagraphBlockKeys.delta: line.delta!.toJson(),
    });
  }
  transaction.afterSelection = transaction.beforeSelection;
  await state.apply(transaction);
}

/// The selected lines that can take a line style. Photos, files and dividers
/// have no text, and a table in a longer selection keeps its cells as they are.
List<Node> _styledLines(EditorState state) {
  final lines = _selectedNodes(state).where((node) => node.delta != null).toList();
  final sameParent = lines.map((line) => line.parent).toSet().length < 2;
  if (sameParent) return lines;
  return lines.where((line) => line.parent?.type != TableCellBlockKeys.type).toList();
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
