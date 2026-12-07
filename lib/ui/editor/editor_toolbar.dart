import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:image_picker/image_picker.dart';

import '../../theme/tokens.dart';
import '../widgets/action_menu.dart';
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import 'attachments.dart';
import 'editor_commands.dart';
import 'table_tools.dart';
import 'links.dart';

/// The bar above the keyboard: Aa (format panel), checklist, table, divider,
/// list, and hide keyboard. The format panel opens above it.
class KeyboardToolbar extends StatelessWidget {
  const KeyboardToolbar({
    super.key,
    required this.editor,
    required this.formatOpen,
    required this.onToggleFormat,
    required this.onDismiss,
    required this.onAttach,
    this.onAttachOpen,
  });

  final EditorState editor;
  final bool formatOpen;
  final VoidCallback onToggleFormat;
  final VoidCallback onDismiss;
  final ValueChanged<ImageSource> onAttach;
  final VoidCallback? onAttachOpen;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          child: formatOpen
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FormatPanel(editor: editor),
                )
              : const SizedBox(width: double.infinity),
        ),
        SizedBox(
          height: NotesMetrics.barHeight,
          child: GlassSurface(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: ListenableBuilder(
              listenable: editor.selectionNotifier,
              builder: (context, _) => ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _ToolButton(
                    label: 'Format',
                    active: formatOpen,
                    onPressed: onToggleFormat,
                    child: Text(
                      'Aa',
                      style: NotesText.headline.copyWith(
                        color: formatOpen ? const Color(0xFFFFFFFF) : colors.label,
                      ),
                    ),
                  ),
                  _ToolButton.icon(
                    CupertinoIcons.checkmark_circle,
                    'Checklist',
                    () => toggleChecklist(editor),
                  ),
                  _ToolButton.icon(CupertinoIcons.table, 'Table', () => insertTable(editor)),
                  if (tableCellAt(editor) != null) _TableToolsButton(editor: editor),
                  ActionMenu<ImageSource>(
                    actions: photoSources,
                    onSelected: onAttach,
                    onOpen: onAttachOpen,
                    builder: (context, open) =>
                        _ToolButton.icon(CupertinoIcons.paperclip, 'Attach Photo', open),
                  ),
                  _ListStyleButton(editor: editor),
                  for (final mark in TextMark.values) _MarkButton(editor: editor, mark: mark),
                  _ToolButton.icon(
                    CupertinoIcons.paintbrush,
                    'Highlight',
                    () => toggleHighlight(editor),
                  ),
                  _ToolButton.icon(
                    CupertinoIcons.link,
                    'Link',
                    () => editLinkAtSelection(context, editor),
                  ),
                  _ToolButton.icon(NotesIcons.keyboardDown, 'Hide Keyboard', onDismiss),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Paragraph styles, inline marks, lists and indentation.
class FormatPanel extends StatelessWidget {
  const FormatPanel({super.key, required this.editor});

  final EditorState editor;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return ListenableBuilder(
      listenable: editor.selectionNotifier,
      builder: (context, _) {
        final style = blockStyleOf(currentNode(editor));
        return GlassSurface(
          radius: 26,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final s in BlockStyle.values)
                      _StyleChip(
                        style: s,
                        selected: s == style,
                        onTap: () => applyBlockStyle(editor, s),
                        colors: colors,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  for (final mark in TextMark.values) _MarkButton(editor: editor, mark: mark),
                  _ToolButton.icon(
                    CupertinoIcons.paintbrush,
                    'Highlight',
                    () => toggleHighlight(editor),
                  ),
                  _ToolButton.icon(
                    CupertinoIcons.link,
                    'Link',
                    () => editLinkAtSelection(context, editor),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _ColorRow(editor: editor),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _ToolButton.icon(
                    CupertinoIcons.list_bullet,
                    'Bulleted List',
                    () => toggleBulletedList(editor),
                  ),
                  _ToolButton.icon(
                    CupertinoIcons.list_number,
                    'Numbered List',
                    () => toggleNumberedList(editor),
                  ),
                  _ToolButton.icon(
                    CupertinoIcons.text_quote,
                    'Block Quote',
                    () => toggleQuote(editor),
                  ),
                  _ToolButton.icon(CupertinoIcons.minus, 'Divider', () => insertDivider(editor)),
                  _ToolButton.icon(
                    CupertinoIcons.decrease_indent,
                    'Decrease Indent',
                    () => outdent(editor),
                  ),
                  _ToolButton.icon(
                    CupertinoIcons.increase_indent,
                    'Increase Indent',
                    () => indent(editor),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The list button of the keyboard bar. It opens the list style menu, which
/// marks the style of the current line.
class _ListStyleButton extends StatefulWidget {
  const _ListStyleButton({required this.editor});

  final EditorState editor;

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
    final current = listStyleOf(currentNode(editor));
    return ActionMenu<ListStyle>(
      actions: [
        for (final style in ListStyle.values)
          MenuAction(style, style.label, icon: _icons[style], checked: style == current),
      ],
      onOpen: () => _caret = editor.selection,
      onSelected: (style) {
        editor.selection ??= _caret;
        applyListStyle(editor, style);
      },
      builder: (context, open) => _ToolButton.icon(CupertinoIcons.list_bullet, 'List Style', open),
    );
  }
}

/// A row of text color dots; the one in use has a ring.
class _ColorRow extends StatelessWidget {
  const _ColorRow({required this.editor});

  final EditorState editor;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final dark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        for (final option in textColors)
          Semantics(
            button: true,
            selected: isTextColorActive(editor, option),
            label: '${option.label} text',
            child: PressScale(
              onPressed: () => applyTextColor(editor, option),
              child: Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isTextColorActive(editor, option)
                        ? colors.label
                        : const Color(0x00000000),
                    width: 2,
                  ),
                ),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: option.light == null
                        ? colors.label
                        : Color(int.parse(dark ? option.dark! : option.light!)),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The floating bar shown in a note when the keyboard is down.
class IdleToolbar extends StatelessWidget {
  const IdleToolbar({
    super.key,
    required this.onChecklist,
    required this.onTable,
    required this.onAttach,
    this.onAttachOpen,
    required this.onCompose,
  });

  final VoidCallback onChecklist;
  final VoidCallback onTable;
  final ValueChanged<ImageSource> onAttach;
  final VoidCallback? onAttachOpen;
  final VoidCallback onCompose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: NotesMetrics.gutter / 2),
      child: Row(
        children: [
          SizedBox(
            height: NotesMetrics.barHeight,
            child: GlassSurface(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  _ToolButton.icon(CupertinoIcons.checkmark_circle, 'Checklist', onChecklist),
                  _ToolButton.icon(CupertinoIcons.table, 'Table', onTable),
                  ActionMenu<ImageSource>(
                    actions: photoSources,
                    onSelected: onAttach,
                    onOpen: onAttachOpen,
                    builder: (context, open) =>
                        _ToolButton.icon(CupertinoIcons.paperclip, 'Attach Photo', open),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          GlassIconButton(
            icon: NotesIcons.compose,
            label: 'New Note',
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
  const _MarkButton({required this.editor, required this.mark});

  final EditorState editor;
  final TextMark mark;

  @override
  Widget build(BuildContext context) {
    final active = isMarkActive(editor, mark);
    return _ToolButton(
      label: mark.name,
      active: active,
      onPressed: () => toggleMark(editor, mark),
      child: Icon(
        _icon,
        size: 20,
        color: active ? const Color(0xFFFFFFFF) : NotesColors.of(context).label,
      ),
    );
  }

  IconData get _icon => switch (mark) {
    TextMark.bold => CupertinoIcons.bold,
    TextMark.italic => CupertinoIcons.italic,
    TextMark.underline => CupertinoIcons.underline,
    TextMark.strikethrough => CupertinoIcons.strikethrough,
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
        child: Container(
          width: 48,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? colors.accent : null,
            borderRadius: BorderRadius.circular(19),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _ThemedIcon extends StatelessWidget {
  const _ThemedIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) => Icon(icon, size: 22, color: NotesColors.of(context).label);
}

class _StyleChip extends StatelessWidget {
  const _StyleChip({
    required this.style,
    required this.selected,
    required this.onTap,
    required this.colors,
  });

  final BlockStyle style;
  final bool selected;
  final VoidCallback onTap;
  final NotesColors colors;

  @override
  Widget build(BuildContext context) {
    final text = switch (style) {
      BlockStyle.title => NotesText.headline.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
      BlockStyle.heading => NotesText.headline,
      BlockStyle.subheading => NotesText.subheadline.copyWith(fontWeight: FontWeight.w600),
      BlockStyle.body => NotesText.subheadline,
      BlockStyle.monostyled => NotesText.subheadline.copyWith(fontFamily: 'monospace'),
    };
    return PressScale(
      onPressed: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 34,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.accent : colors.fill,
          borderRadius: BorderRadius.circular(17),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Text(
          style.label,
          style: text.copyWith(color: selected ? const Color(0xFFFFFFFF) : colors.label),
          maxLines: 1,
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) => ActionMenu<TableEdit>(
    actions: tableMenuActions,
    onOpen: () => _cell = tableCellAt(widget.editor),
    onSelected: (edit) {
      final cell = _cell;
      if (cell != null) editTable(widget.editor, cell, edit);
    },
    builder: (context, open) =>
        _ToolButton.icon(CupertinoIcons.table_badge_more, 'Table Tools', open),
  );
}

const tableMenuActions = [
  MenuAction(TableEdit.rowAbove, 'Add Row Above', icon: CupertinoIcons.arrow_up_to_line),
  MenuAction(TableEdit.rowBelow, 'Add Row Below', icon: CupertinoIcons.arrow_down_to_line),
  MenuAction(TableEdit.columnLeft, 'Add Column Left', icon: CupertinoIcons.arrow_left_to_line),
  MenuAction(TableEdit.columnRight, 'Add Column Right', icon: CupertinoIcons.arrow_right_to_line),
  MenuAction(
    TableEdit.deleteRow,
    'Delete Row',
    icon: CupertinoIcons.minus_rectangle,
    dividerBefore: true,
  ),
  MenuAction(TableEdit.deleteColumn, 'Delete Column', icon: CupertinoIcons.minus_rectangle),
  MenuAction(TableEdit.deleteTable, 'Delete Table', icon: CupertinoIcons.trash, destructive: true),
];
