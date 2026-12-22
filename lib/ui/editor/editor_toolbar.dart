import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../widgets/action_menu.dart';
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import 'attachments.dart';
import 'editor_commands.dart';
import 'table_tools.dart';
import 'toolbar_icons.dart';
import 'links.dart';
import 'editor_surface.dart';

enum ChecklistAction { changeStyle, uncheckAll, moveChecked }

/// Keyboard controls follow the selection without rebuilding the document.
class KeyboardToolbar extends StatefulWidget {
  const KeyboardToolbar({
    super.key,
    required this.editor,
    required this.onDismiss,
    required this.onAttach,
    required this.onChecklistAction,
    this.onAttachOpen,
    this.capture,
  });

  final EditorState editor;
  final VoidCallback onDismiss;
  final ValueChanged<AttachSource> onAttach;
  final ValueChanged<ChecklistAction> onChecklistAction;
  final VoidCallback? onAttachOpen;
  final AttachmentCapture? capture;

  @override
  State<KeyboardToolbar> createState() => _KeyboardToolbarState();
}

class _KeyboardToolbarState extends State<KeyboardToolbar> with WidgetsBindingObserver {
  final _formatOpen = ValueNotifier(false);
  final _panelKey = GlobalKey();
  final _hasRange = ValueNotifier(false);
  final _inTable = ValueNotifier(false);
  final _inChecklist = ValueNotifier(false);
  final _block = ValueNotifier<BlockStyle?>(null);
  final _list = ValueNotifier<ListStyle?>(null);
  final _marks = {for (final mark in TextMark.values) mark: ValueNotifier(false)};
  final _colors = ValueNotifier<List<bool>>(const []);
  Selection? _range;
  Node? _node;
  late final StreamSubscription<EditorTransactionValue> _transactions;
  bool _keyboardShown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _keyboardShown = View.of(context).viewInsets.bottom > 0;
    });
    widget.editor.selectionNotifier.addListener(_refresh);
    _transactions = widget.editor.transactionStream.listen((event) {
      if (event.$1 != TransactionTime.after) return;
      if (!_hasRange.value && event.$2.operations.every((op) => op is UpdateTextOperation)) {
        return;
      }
      // A transaction can replace selected nodes before moving the selection.
      scheduleMicrotask(() {
        if (mounted) _refresh(force: true);
      });
    });
    _refresh();
  }

  void _refresh({bool force = false}) {
    final editor = widget.editor;
    final selection = editor.selection;
    final range = selection?.isCollapsed == false ? selection : null;
    _hasRange.value = range != null;
    if (range != null) {
      _formatOpen.value = false;
      if (force || range != _range) {
        for (final entry in _marks.entries) {
          entry.value.value = isMarkActive(editor, entry.key);
        }
        final colors = [for (final option in textColors) isTextColorActive(editor, option)];
        if (!listEquals(colors, _colors.value)) _colors.value = colors;
      }
      _range = range;
      return;
    }
    _range = null;

    final node = currentNode(editor);
    if (!force && identical(node, _node)) return;
    _node = node;
    _inChecklist.value = node?.type == TodoListBlockKeys.type;
    _inTable.value = tableCellAt(editor) != null;
    _block.value = blockStyleOf(node);
    _list.value = listStyleOf(node);
  }

  /// Closing the keyboard ends editing, as in Notes: the toolbar gives way to
  /// the page's bottom bar. A sheet or page pushed on top can take the
  /// keyboard with it while editing continues.
  @override
  void didChangeMetrics() {
    final shown = View.of(context).viewInsets.bottom > 0;
    final hidden = _keyboardShown && !shown;
    _keyboardShown = shown;
    if (!hidden) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    widget.onDismiss();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.editor.autoScrollBottomInset = 0;
    _transactions.cancel();
    widget.editor.selectionNotifier.removeListener(_refresh);
    _formatOpen.dispose();
    _hasRange.dispose();
    _inTable.dispose();
    _inChecklist.dispose();
    _block.dispose();
    _list.dispose();
    for (final mark in _marks.values) {
      mark.dispose();
    }
    _colors.dispose();
    super.dispose();
  }

  /// Tells the editor how much of the page the Format panel covers, so the line
  /// being typed stays above it.
  void _reservePanel(Duration _) {
    if (!mounted) return;
    final editor = widget.editor;
    final panel = _panelKey.currentContext?.findRenderObject() as RenderBox?;
    final media = MediaQuery.of(context);
    final covered = panel == null || !panel.hasSize
        ? 0.0
        : media.size.height - media.viewInsets.bottom - panel.localToGlobal(Offset.zero).dy;
    if (editor.autoScrollBottomInset == covered) return;
    editor.autoScrollBottomInset = covered;
    if (covered == 0) return;
    final caret = editor.selectionRects().lastOrNull;
    if (caret == null) return;
    editor.autoScroller?.revealCaret(
      caret.centerRight,
      edgeOffset: editor.autoScrollEdgeOffset,
      duration: const Duration(milliseconds: 250),
    );
  }

  void _openFormat() => _formatOpen.value = true;

  void _closeFormat() => _formatOpen.value = false;

  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    return ValueListenableBuilder(
      valueListenable: _formatOpen,
      builder: (context, open, toolbar) {
        WidgetsBinding.instance.addPostFrameCallback(_reservePanel);
        if (!open) return toolbar!;

        final keyboard = MediaQuery.viewInsetsOf(context).bottom;
        final availableHeight =
            MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).vertical - keyboard;
        final panel = ConstrainedBox(
          key: _panelKey,
          constraints: BoxConstraints(maxHeight: (availableHeight / 2).clamp(0.0, double.infinity)),
          child: _FormatPanel(
            editor: editor,
            block: _block,
            list: _list,
            colors: _colors,
            onClose: _closeFormat,
          ),
        );
        if (keyboard > 0) return panel;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [panel, const SizedBox(height: 6), toolbar!],
        );
      },
      child: EditorSurface(
        radius: 24,
        padding: EdgeInsets.zero,
        child: SizedBox(
          height: 48,
          child: ValueListenableBuilder(
            valueListenable: _hasRange,
            builder: (context, selected, child) =>
                selected ? _SelectionTools(editor: editor, marks: _marks, colors: _colors) : child!,
            child: _editingTools(context, editor),
          ),
        ),
      ),
    );
  }

  Widget _editingTools(BuildContext context, EditorState editor) {
    final tools = <Widget>[
      ValueListenableBuilder(
        valueListenable: _formatOpen,
        builder: (context, open, _) => _ToolButton(
          label: context.l10n.format,
          active: open,
          onPressed: open ? _closeFormat : _openFormat,
          child: Text(
            'Aa',
            style: NotesText.headline.copyWith(
              fontSize: 25,
              fontWeight: FontWeight.w400,
              height: 1,
              letterSpacing: -0.4,
              color: open ? const Color(0xFFFFFFFF) : NotesColors.of(context).label,
            ),
          ),
        ),
      ),
      ValueListenableBuilder(
        valueListenable: _inChecklist,
        builder: (context, inChecklist, child) => inChecklist
            ? EditorActionMenu<ChecklistAction>(
                actions: [
                  MenuAction(ChecklistAction.changeStyle, context.l10n.removeChecklistStyle),
                  MenuAction(ChecklistAction.uncheckAll, context.l10n.uncheckAll),
                  MenuAction(ChecklistAction.moveChecked, context.l10n.moveCheckedToBottom),
                ],
                onSelected: widget.onChecklistAction,
                builder: (context, open) =>
                    _ToolButton.glyph(ToolbarGlyph.checklist, context.l10n.checklist, open),
              )
            : child!,
        child: _ToolButton.glyph(
          ToolbarGlyph.checklist,
          context.l10n.checklist,
          () => toggleChecklist(editor),
        ),
      ),
      ValueListenableBuilder(
        valueListenable: _inTable,
        builder: (context, inTable, child) => inTable ? _TableToolsButton(editor: editor) : child!,
        child: _ToolButton.glyph(ToolbarGlyph.table, context.l10n.table, () => insertTable(editor)),
      ),
      EditorActionMenu<AttachSource>(
        actions: attachmentSources(context, capture: widget.capture),
        onSelected: widget.onAttach,
        onOpen: widget.onAttachOpen,
        builder: (context, open) =>
            _ToolButton.icon(CupertinoIcons.paperclip, context.l10n.attach, open),
      ),
      ListenableBuilder(
        listenable: Listenable.merge([_list, _block]),
        builder: (context, _) => _ListStyleButton(editor: editor, current: _list.value),
      ),
      for (final mark in TextMark.values)
        ListenableBuilder(
          listenable: Listenable.merge([editor.toggledStyleNotifier, editor.selectionNotifier]),
          builder: (_, _) =>
              _MarkButton(editor: editor, mark: mark, active: _caretMarkActive(editor, mark)),
        ),
      _ToolButton.icon(NotesIcons.keyboardDown, context.l10n.hideKeyboard, widget.onDismiss),
    ];
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      separatorBuilder: (_, _) => const SizedBox(width: 23.6),
      itemCount: tools.length,
      itemBuilder: (_, index) => tools[index],
    );
  }
}

/// Text marks are available only while a range is selected.
class _SelectionTools extends StatelessWidget {
  const _SelectionTools({required this.editor, required this.marks, required this.colors});

  final EditorState editor;
  final Map<TextMark, ValueNotifier<bool>> marks;
  final ValueListenable<List<bool>> colors;

  @override
  Widget build(BuildContext context) => ListView(
    scrollDirection: Axis.horizontal,
    children: [
      for (final mark in TextMark.values)
        ValueListenableBuilder(
          valueListenable: marks[mark]!,
          builder: (context, active, _) => _MarkButton(editor: editor, mark: mark, active: active),
        ),
      _ToolButton.icon(
        CupertinoIcons.paintbrush,
        context.l10n.highlight,
        () => toggleHighlight(editor),
      ),
      ValueListenableBuilder(
        valueListenable: colors,
        builder: (context, checked, _) => EditorActionMenu<TextColorOption>(
          actions: [
            for (final (i, option) in textColors.indexed)
              MenuAction(option, option.label(context.l10n), checked: checked[i]),
          ],
          onSelected: (option) => applyTextColor(editor, option),
          builder: (context, open) =>
              _ToolButton.icon(CupertinoIcons.color_filter, context.l10n.textColor, open),
        ),
      ),
      _ToolButton.icon(
        CupertinoIcons.link,
        context.l10n.link,
        () => editLinkAtSelection(context, editor),
      ),
    ],
  );
}

/// The list button of the keyboard bar. It opens the list style menu, which
/// marks the style of the current line.
class _ListStyleButton extends StatefulWidget {
  const _ListStyleButton({required this.editor, required this.current});

  final EditorState editor;
  final ListStyle? current;

  @override
  State<_ListStyleButton> createState() => _ListStyleButtonState();
}

class _ListStyleButtonState extends State<_ListStyleButton> {
  /// The caret when the menu opened; the menu may clear the selection.
  Selection? _caret;

  static const _icons = {
    ListStyle.bulleted: CupertinoIcons.list_bullet,
    ListStyle.dashed: CupertinoIcons.list_dash,
    ListStyle.numbered: CupertinoIcons.list_number,
    ListStyle.quote: CupertinoIcons.text_quote,
    ListStyle.monostyled: CupertinoIcons.chevron_left_slash_chevron_right,
    ListStyle.divider: CupertinoIcons.minus,
  };

  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    final node = currentNode(editor);
    final heading = node?.type == HeadingBlockKeys.type && node?.path.length == 1 ? node : null;
    return EditorActionMenu<Object>(
      actions: [
        for (final style in ListStyle.values)
          MenuAction(
            style,
            style.label(context.l10n),
            icon: _icons[style],
            checked: style == widget.current,
          ),
        MenuAction('link', context.l10n.link, icon: CupertinoIcons.link, dividerBefore: true),
        MenuAction('outdent', context.l10n.decreaseIndent, icon: CupertinoIcons.decrease_indent),
        MenuAction('indent', context.l10n.increaseIndent, icon: CupertinoIcons.increase_indent),
        if (heading != null && heading.attributes[collapsedKey] != true)
          MenuAction('fold', context.l10n.collapseSection, icon: CupertinoIcons.chevron_down),
      ],
      onOpen: () => _caret = editor.selection,
      onSelected: (style) {
        editor.selection ??= _caret;
        switch (style) {
          case ListStyle():
            applyListStyle(editor, style);
          case 'link':
            editLinkAtSelection(context, editor);
          case 'outdent':
            outdent(editor);
          case 'indent':
            indent(editor);
          case 'fold':
            final node = currentNode(editor);
            if (node?.type == HeadingBlockKeys.type && node?.path.length == 1) {
              toggleCollapsed(editor, node!);
            }
        }
      },
      builder: (context, open) =>
          _ToolButton.glyph(ToolbarGlyph.bulletList, context.l10n.listStyle, open),
    );
  }
}

/// The floating bar shown in a note when the keyboard is down.
class IdleToolbar extends StatelessWidget {
  const IdleToolbar({
    super.key,
    this.editable = true,
    required this.onChecklist,
    required this.onAttach,
    this.onAttachOpen,
    required this.onCompose,
    this.capture,
  });

  final bool editable;
  final VoidCallback onChecklist;
  final ValueChanged<AttachSource> onAttach;
  final VoidCallback? onAttachOpen;
  final VoidCallback onCompose;
  final AttachmentCapture? capture;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: NotesMetrics.gutter / 2, right: 20),
      child: Row(
        children: [
          if (editable)
            SizedBox(
              height: NotesMetrics.barHeight,
              child: EditorSurface(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    _ToolButton.glyph(ToolbarGlyph.checklist, context.l10n.checklist, onChecklist),
                    ActionMenu<AttachSource>(
                      border: editorOverlayBorder(context),
                      surfaceColor: editorOverlayColor(context),
                      actions: attachmentSources(context, capture: capture),
                      onSelected: onAttach,
                      onOpen: onAttachOpen,
                      builder: (context, open) =>
                          _ToolButton.icon(CupertinoIcons.paperclip, context.l10n.attach, open),
                    ),
                  ],
                ),
              ),
            ),
          const Spacer(),
          GlassIconButton(
            icon: NotesIcons.compose,
            showEdge: true,
            label: context.l10n.newNote,
            size: NotesMetrics.barHeight,
            onPressed: onCompose,
          ),
        ],
      ),
    );
  }
}

/// A bold, italic, underline or strikethrough toggle that shows whether the mark is on.
class _MarkButton extends StatelessWidget {
  const _MarkButton({required this.editor, required this.mark, required this.active});

  final EditorState editor;
  final TextMark mark;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return _ToolButton(
      label: mark.label(context.l10n),
      active: active,
      onPressed: () => toggleMark(editor, mark),
      child: Text(
        _letter,
        textScaler: TextScaler.noScaling,
        style: NotesText.headline.copyWith(
          fontSize: 25,
          height: 1,
          fontWeight: mark == TextMark.bold ? FontWeight.w700 : FontWeight.w400,
          fontStyle: mark == TextMark.italic ? FontStyle.italic : FontStyle.normal,
          decoration: switch (mark) {
            TextMark.underline => TextDecoration.underline,
            TextMark.strikethrough => TextDecoration.lineThrough,
            _ => TextDecoration.none,
          },
          decorationThickness: 1.6,
          color: active ? const Color(0xFFFFFFFF) : NotesColors.of(context).label,
        ),
      ),
    );
  }

  // The reference bar shows the letters themselves, styled as they apply.
  String get _letter => switch (mark) {
    TextMark.bold => 'B',
    TextMark.italic => 'I',
    TextMark.underline => 'U',
    TextMark.strikethrough => 'S',
  };
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.label,
    required this.onPressed,
    required this.child,
    this.active = false,
  });

  _ToolButton.icon(IconData icon, String label, VoidCallback onPressed)
    : this(label: label, onPressed: onPressed, child: _ThemedIcon(icon));

  _ToolButton.glyph(ToolbarGlyph glyph, String label, VoidCallback onPressed)
    : this(label: label, onPressed: onPressed, child: _ThemedGlyph(glyph));

  final String label;
  final VoidCallback onPressed;
  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: PressScale(
        onPressed: onPressed,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: active
                  ? BoxDecoration(color: colors.accent, shape: BoxShape.circle)
                  : null,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemedIcon extends StatelessWidget {
  const _ThemedIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) => HeavyIcon(icon, color: NotesColors.of(context).label);
}

class _ThemedGlyph extends StatelessWidget {
  const _ThemedGlyph(this.glyph);

  final ToolbarGlyph glyph;

  @override
  Widget build(BuildContext context) => ToolbarIcon(glyph, color: NotesColors.of(context).label);
}

/// The Table menu, shown while the caret is in a table. The cell is read when
/// the menu opens, since the menu may clear the selection.
class _TableToolsButton extends StatefulWidget {
  const _TableToolsButton({required this.editor});

  final EditorState editor;

  @override
  State<_TableToolsButton> createState() => _TableToolsButtonState();
}

class _TableToolsButtonState extends State<_TableToolsButton> {
  TableSpot? _cell;

  @override
  Widget build(BuildContext context) => EditorActionMenu<TableEdit>(
    actions: tableMenuActions(context),
    onOpen: () => _cell = tableCellAt(widget.editor),
    onSelected: (edit) {
      final cell = _cell;
      if (cell != null) editTable(widget.editor, cell, edit);
    },
    builder: (context, open) =>
        _ToolButton.icon(CupertinoIcons.table_badge_more, context.l10n.tableActions, open),
  );
}

List<MenuAction<TableEdit>> tableMenuActions(BuildContext context) => [
  MenuAction(TableEdit.rowAbove, context.l10n.addRowAbove, icon: CupertinoIcons.arrow_up_to_line),
  MenuAction(TableEdit.rowBelow, context.l10n.addRowBelow, icon: CupertinoIcons.arrow_down_to_line),
  MenuAction(
    TableEdit.columnLeft,
    context.l10n.addColumnLeft,
    icon: CupertinoIcons.arrow_left_to_line,
  ),
  MenuAction(
    TableEdit.columnRight,
    context.l10n.addColumnRight,
    icon: CupertinoIcons.arrow_right_to_line,
  ),
  MenuAction(
    TableEdit.deleteRow,
    context.l10n.deleteRow,
    icon: CupertinoIcons.minus_rectangle,
    dividerBefore: true,
  ),
  MenuAction(
    TableEdit.deleteColumn,
    context.l10n.deleteColumn,
    icon: CupertinoIcons.minus_rectangle,
  ),
  MenuAction(
    TableEdit.deleteTable,
    context.l10n.deleteTable,
    icon: CupertinoIcons.trash,
    destructive: true,
  ),
];

/// Whether [mark] applies at a collapsed caret: the style toggled for the
/// next character, or else the mark of the character before the caret.
bool _caretMarkActive(EditorState editor, TextMark mark) {
  final selection = editor.selection;
  if (selection != null && !selection.isCollapsed) return isMarkActive(editor, mark);
  final caret = selection?.end;
  final previous = caret == null || caret.offset == 0
      ? null
      : editor.getNodeAtPath(caret.path)?.delta?.slice(caret.offset - 1, caret.offset);
  return (editor.toggledStyle[mark.key] ??
          previous?.everyAttributes((attrs) => attrs[mark.key] == true) ??
          false) ==
      true;
}

/// The Notes Format panel: paragraph styles, text marks and colors, then
/// lists, indents and quote, in grouped capsules.
class _FormatPanel extends StatelessWidget {
  const _FormatPanel({
    required this.editor,
    required this.block,
    required this.list,
    required this.colors,
    required this.onClose,
  });

  final EditorState editor;
  final ValueListenable<BlockStyle?> block;
  final ValueListenable<ListStyle?> list;
  final ValueListenable<List<bool>> colors;
  final VoidCallback onClose;

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final palette = NotesColors.of(context);
    return EditorSurface(
      radius: 28,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: ListView(
        primary: false,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    strings.format,
                    style: NotesText.headline.copyWith(color: palette.label),
                  ),
                ),
              ),
              Semantics(
                container: true,
                button: true,
                label: strings.close,
                child: PressScale(
                  onPressed: onClose,
                  child: SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: palette.fill, shape: BoxShape.circle),
                        child: SizedBox.square(
                          dimension: 30,
                          child: Icon(
                            CupertinoIcons.xmark,
                            size: 14,
                            color: palette.secondaryLabel,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ValueListenableBuilder(
            valueListenable: block,
            builder: (context, selected, _) =>
                _StyleRow(selected: selected, onSelect: (style) => applyBlockStyle(editor, style)),
          ),
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: Listenable.merge([
              editor.toggledStyleNotifier,
              editor.selectionNotifier,
              colors,
            ]),
            builder: (context, _) => Row(
              children: [
                Expanded(
                  flex: 4,
                  child: _Capsule(
                    children: [
                      for (final mark in TextMark.values)
                        _Segment(
                          label: mark.label(strings),
                          active: _caretMarkActive(editor, mark),
                          onTap: () => toggleMark(editor, mark),
                          builder: (color) => _markLetter(mark, color),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: _gap),
                Expanded(
                  flex: 2,
                  child: _Capsule(
                    children: [
                      _Segment(
                        label: strings.highlight,
                        onTap: () => toggleHighlight(editor),
                        builder: (color) => Icon(CupertinoIcons.paintbrush, size: 20, color: color),
                      ),
                      EditorActionMenu<TextColorOption>(
                        actions: [
                          for (final (i, option) in textColors.indexed)
                            MenuAction(
                              option,
                              option.label(strings),
                              checked: i < colors.value.length && colors.value[i],
                            ),
                        ],
                        onSelected: (option) => applyTextColor(editor, option),
                        builder: (context, open) => _Segment(
                          label: strings.textColor,
                          onTap: open,
                          builder: (_) => const _ColorDot(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: _gap),
          ValueListenableBuilder(
            valueListenable: list,
            builder: (context, current, _) => Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _Capsule(
                    children: [
                      for (final (style, icon) in const [
                        (ListStyle.bulleted, CupertinoIcons.list_bullet),
                        (ListStyle.dashed, CupertinoIcons.list_dash),
                        (ListStyle.numbered, CupertinoIcons.list_number),
                      ])
                        _Segment(
                          label: style.label(strings),
                          active: current == style,
                          onTap: () => applyListStyle(editor, style),
                          builder: (color) => Icon(icon, size: 20, color: color),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: _gap),
                Expanded(
                  flex: 2,
                  child: _Capsule(
                    children: [
                      _Segment(
                        label: strings.decreaseIndent,
                        onTap: () => outdent(editor),
                        builder: (color) =>
                            Icon(CupertinoIcons.decrease_indent, size: 20, color: color),
                      ),
                      _Segment(
                        label: strings.increaseIndent,
                        onTap: () => indent(editor),
                        builder: (color) =>
                            Icon(CupertinoIcons.increase_indent, size: 20, color: color),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: _gap),
                Expanded(
                  child: _Capsule(
                    children: [
                      _Segment(
                        label: ListStyle.quote.label(strings),
                        active: current == ListStyle.quote,
                        onTap: () => applyListStyle(editor, ListStyle.quote),
                        builder: (color) => Icon(CupertinoIcons.text_quote, size: 20, color: color),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _markLetter(TextMark mark, Color color) => Text(
    switch (mark) {
      TextMark.bold => 'B',
      TextMark.italic => 'I',
      TextMark.underline => 'U',
      TextMark.strikethrough => 'S',
    },
    textScaler: TextScaler.noScaling,
    style: NotesText.headline.copyWith(
      fontSize: 19,
      height: 1,
      fontWeight: mark == TextMark.bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: mark == TextMark.italic ? FontStyle.italic : FontStyle.normal,
      decoration: switch (mark) {
        TextMark.underline => TextDecoration.underline,
        TextMark.strikethrough => TextDecoration.lineThrough,
        _ => TextDecoration.none,
      },
      decorationColor: color,
      color: color,
    ),
  );
}

/// The paragraph styles, each written in its own style, on one row.
class _StyleRow extends StatelessWidget {
  const _StyleRow({required this.selected, required this.onSelect});

  final BlockStyle? selected;
  final ValueChanged<BlockStyle> onSelect;

  static const _height = 40.0;
  static const _padding = EdgeInsets.symmetric(horizontal: 5);
  static const _gap = EdgeInsets.symmetric(horizontal: 2);

  @override
  Widget build(BuildContext context) {
    final palette = NotesColors.of(context);
    final strings = context.l10n;
    return SizedBox(
      height: _height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final style in BlockStyle.values)
            _item(context, style, style.label(strings), palette),
        ],
      ),
    );
  }

  Widget _item(BuildContext context, BlockStyle style, String label, NotesColors palette) {
    final active = style == selected;
    final sample = _sample(style).copyWith(color: active ? const Color(0xFFFFFFFF) : palette.label);
    // Give long translations more space before scaling their labels down.
    final painter = TextPainter(
      text: TextSpan(text: label, style: sample),
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    )..layout();
    final flex = (painter.width + _padding.horizontal + _gap.horizontal).ceil();
    painter.dispose();

    return Expanded(
      flex: flex,
      child: Semantics(
        button: true,
        selected: active,
        child: PressScale(
          onPressed: () => onSelect(style),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: _height,
              margin: _gap,
              padding: _padding,
              decoration: ShapeDecoration(
                shape: const StadiumBorder(),
                color: active ? palette.accent : null,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, maxLines: 1, textScaler: TextScaler.noScaling, style: sample),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Each label previews its style, scaled to fit one row.
  TextStyle _sample(BlockStyle style) => switch (style) {
    BlockStyle.title => NotesText.title3.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
    BlockStyle.heading => NotesText.headline.copyWith(fontSize: 15),
    BlockStyle.subheading => NotesText.subheadline.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
    BlockStyle.body => NotesText.body.copyWith(fontSize: 14),
    BlockStyle.monostyled => NotesText.subheadline.copyWith(fontSize: 12, fontFamily: 'monospace'),
  };
}

/// Segments that act as one control: a filled capsule with hairlines
/// between its parts.
class _Capsule extends StatelessWidget {
  const _Capsule({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = NotesColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: ColoredBox(
        color: palette.fill,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              for (final (i, child) in children.indexed) ...[
                if (i > 0)
                  SizedBox(width: 1, height: 24, child: ColoredBox(color: palette.separator)),
                Expanded(child: child),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.onTap,
    required this.builder,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;
  final Widget Function(Color color) builder;

  @override
  Widget build(BuildContext context) {
    final palette = NotesColors.of(context);
    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          color: active ? palette.accent : const Color(0x00000000),
          alignment: Alignment.center,
          child: ExcludeSemantics(child: builder(active ? const Color(0xFFFFFFFF) : palette.label)),
        ),
      ),
    );
  }
}

/// The text color button: a small wheel of the text colors.
class _ColorDot extends StatelessWidget {
  const _ColorDot();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 22,
    child: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: SweepGradient(
          colors: [
            Color(0xFFFF453A),
            Color(0xFFFF9F0A),
            Color(0xFFFFD60A),
            Color(0xFF32D74B),
            Color(0xFF0A84FF),
            Color(0xFFBF5AF2),
            Color(0xFFFF453A),
          ],
        ),
      ),
    ),
  );
}
