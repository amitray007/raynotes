import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../theme/tokens.dart';
import 'editor_commands.dart';
import 'find_in_note.dart';
import 'media_block.dart';

/// Editor text styles matching Notes: Title 28, Heading 22, Subheading 17
/// semibold, Body 17.
///
/// [scale] is the note's text size, [find] draws the hits of Find in Note.
EditorStyle notesEditorStyle(
  NotesColors colors, {
  TextSpanDecoratorForAttribute? links,
  FindController? find,
  double scale = 1,
  NoteFont font = NoteFont.inter,
  bool dark = false,
  TextDirection direction = TextDirection.ltr,
}) {
  final textConfig = TextStyleConfiguration(
    text: NotesText.body.copyWith(color: noteInk(colors), height: 1.35, fontFamily: font.family),
    bold: const TextStyle(fontWeight: FontWeight.w700),
    href: TextStyle(
      color: colors.accent,
      decoration: TextDecoration.underline,
      decorationColor: colors.accent,
    ),
    code: TextStyle(fontFamily: 'monospace', backgroundColor: colors.fill),
    lineHeight: 1.35,
  );
  // The leading margin comes from each block (see collapsible.dart), so
  // headings can draw their chevron in it.
  final padding = const EdgeInsetsDirectional.only(end: 20).resolve(direction);
  final decorator = _decorator(dark, links, find);
  // The web build behaves like a desktop editor (mouse selection, hover).
  return kIsWeb
      ? EditorStyle.desktop(
          padding: padding,
          defaultTextDirection: direction == TextDirection.rtl
              ? blockComponentTextDirectionAuto
              : null,
          cursorColor: colors.accent,
          selectionColor: colors.selection,
          textStyleConfiguration: textConfig,
          textSpanDecorator: decorator,
          textScaleFactor: scale,
        )
      : EditorStyle.mobile(
          padding: padding,
          defaultTextDirection: direction == TextDirection.rtl
              ? blockComponentTextDirectionAuto
              : null,
          cursorColor: colors.accent,
          dragHandleColor: colors.accent,
          selectionColor: colors.selection,
          textStyleConfiguration: textConfig,
          textSpanDecorator: decorator,
          textScaleFactor: scale,
          magnifierSize: const Size(96, 48),
        );
}

/// Draws text colors for the theme, then links, then the find hits.
TextSpanDecoratorForAttribute _decorator(
  bool dark,
  TextSpanDecoratorForAttribute? links,
  FindController? find,
) {
  return (context, node, index, text, before, after) {
    final colored = dark ? _recolor(text, before) : before;
    final span = links?.call(context, node, index, text, colored, after) ?? colored;
    if (find == null || !find.hasMatches(node) || span is! TextSpan) return span;
    final inserts = node.delta!.whereType<TextInsert>();
    final offset = inserts.take(index).fold(0, (sum, op) => sum + op.length);
    return find.highlight(node, offset, span, const Color(0x66FFD60A), const Color(0xCCFF9500));
  };
}

/// Swaps a stored text color for its dark mode variant.
final _darkTextColors = {
  for (final option in textColors)
    if (option.light != null) option.light!: Color(int.parse(option.dark!)),
};

TextSpan _recolor(TextInsert text, TextSpan span) {
  final stored = text.attributes?[AppFlowyRichTextKeys.textColor];
  final color = _darkTextColors[stored];
  if (color == null) return span;
  return TextSpan(
    text: span.text,
    style: span.style?.copyWith(color: color),
    recognizer: span.recognizer,
    children: span.children,
  );
}

/// Note text, measured from iOS 27 Notes: softer than the system label,
/// which stays pure black or white for the bars and buttons.
Color noteInk(NotesColors colors) =>
    colors.label.computeLuminance() > 0.5 ? const Color(0xFFDDDDDD) : const Color(0xFF3F3F3F);

Map<String, BlockComponentBuilder> notesBlockBuilders(
  NotesColors colors, {
  required EditorState editor,
  AppLocalizations? strings,
  void Function(Node item)? onChecked,
}) {
  final config = BlockComponentConfiguration(
    padding: (_) => const EdgeInsets.symmetric(vertical: 3),
    placeholderText: (_) => ' ',
    placeholderTextStyle: (_, {textSpan}) => NotesText.body.copyWith(color: colors.tertiaryLabel),
  );
  return {
    ...standardBlockComponentBuilderMap,
    attachmentBlockType: AttachmentBlockBuilder(editor),
    TableBlockKeys.type: TableBlockComponentBuilder(
      configuration: config.copyWith(
        padding: (_) => const EdgeInsets.symmetric(vertical: tableGap),
      ),
      menuBuilder: (_, _, _, _, _, _) => const SizedBox.shrink(),
      // Notes draws tables with faint hairlines and roomy columns.
      tableStyle: TableStyle(
        colWidth: tableColumnWidth,
        rowHeight: tableRowHeight,
        borderWidth: 1,
        borderColor: _tableLine(colors),
        borderHoverColor: colors.accent,
        // Touch edits tables through the table menu; only a mouse hovers.
        addButtons: kIsWeb,
        scrollPadding: kIsWeb
            ? const EdgeInsets.only(top: 10, left: 10, bottom: 4)
            : EdgeInsets.zero,
      ),
    ),
    ParagraphBlockKeys.type: ParagraphBlockComponentBuilder(
      configuration: config.copyWith(
        padding: (node) => _tableRow(node) == null
            ? const EdgeInsets.symmetric(vertical: 3)
            : const EdgeInsets.fromLTRB(4, 7, 4, 7),
        textStyle: (node, {textSpan}) {
          if (node.attributes['monostyled'] == true) {
            return TextStyle(fontFamily: 'monospace', fontSize: 15, color: noteInk(colors));
          }
          // Table text runs a size smaller, with a bold header row.
          return switch (_tableRow(node)) {
            null => const TextStyle(),
            0 => const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            _ => const TextStyle(fontSize: 15),
          };
        },
      ),
    ),
    HeadingBlockKeys.type: HeadingBlockComponentBuilder(
      configuration: config.copyWith(
        padding: (node) => _headingPadding(node.attributes[HeadingBlockKeys.level] as int? ?? 1),
        placeholderText: (node) => node.path.equals([0]) ? (strings ?? englishStrings).title : ' ',
      ),
      textStyleBuilder: (level) =>
          _headingStyle(level, editor.editorStyle.textStyleConfiguration.text.fontFamily),
    ),
    TodoListBlockKeys.type: TodoListBlockComponentBuilder(
      configuration: config,
      iconBuilder: (context, node, onCheck) => _ChecklistCircle(
        checked: node.attributes[TodoListBlockKeys.checked] == true,
        // A read-only note keeps its checklist as it is.
        onTap: !editor.editable
            ? null
            : () {
                onCheck();
                onChecked?.call(node);
              },
        colors: colors,
      ),
      // No color here: a block style color would hide text colors.
      textStyleBuilder: (checked) => const TextStyle(),
    ),
    BulletedListBlockKeys.type: BulletedListBlockComponentBuilder(
      configuration: config,
      iconBuilder: (context, node) =>
          _Bullet(node: node, color: noteInk(colors), scale: editor.editorStyle.textScaleFactor),
    ),
    NumberedListBlockKeys.type: NumberedListBlockComponentBuilder(configuration: config),
    QuoteBlockKeys.type: QuoteBlockComponentBuilder(
      // Notes draws a quote with a thin grey bar.
      iconBuilder: (context, node) => Container(
        width: 3,
        margin: const EdgeInsets.only(right: 10),
        decoration: BoxDecoration(
          color: colors.tertiaryLabel,
          borderRadius: BorderRadius.circular(1.5),
        ),
      ),
      configuration: config.copyWith(
        textStyle: (_, {textSpan}) => TextStyle(color: colors.secondaryLabel),
      ),
    ),
    DividerBlockKeys.type: DividerBlockComponentBuilder(
      configuration: config.copyWith(padding: (_) => const EdgeInsets.symmetric(vertical: 10)),
      lineColor: colors.separator,
      height: 1,
    ),
  };
}

/// The space above and below a table.
const tableGap = 10.0;

/// The default size of a new table cell.
const tableColumnWidth = 120.0;
const tableRowHeight = 36.0;

/// The table grid: lighter than a divider, as in Notes.
Color _tableLine(NotesColors colors) =>
    colors.label.computeLuminance() > 0.5 ? const Color(0x2EFFFFFF) : const Color(0x1A000000);

/// The row of the table cell that holds [node], or null outside a table.
int? _tableRow(Node node) {
  final cell = node.parent;
  if (cell?.type != TableCellBlockKeys.type) return null;
  return cell!.attributes[TableCellBlockKeys.rowPosition] as int?;
}

/// Notes adds no extra space around headings; blank lines set the rhythm.
EdgeInsets _headingPadding(int level) => const EdgeInsets.symmetric(vertical: 3);

/// The iOS sizes, with tracking for Inter: its letters run wider than SF Pro,
/// so the SF tracking values would push a two-line title onto three lines.
TextStyle _headingStyle(int level, String? font) => (switch (level) {
  1 => NotesText.title1.copyWith(height: 36 / 28, letterSpacing: -0.5),
  2 => NotesText.title2.copyWith(letterSpacing: -0.3),
  _ => NotesText.headline.copyWith(letterSpacing: -0.3),
}).copyWith(fontFamily: font);

/// The bullet of a bulleted line: a dot that changes with the nesting level,
/// or an en dash for a dashed line.
class _Bullet extends StatelessWidget {
  const _Bullet({required this.node, required this.color, required this.scale});

  final Node node;
  final Color color;
  final double scale;

  static const _dots = ['●', '◯', '□'];

  @override
  Widget build(BuildContext context) {
    var level = 0;
    for (var p = node.parent; p != null; p = p.parent) {
      if (p.type == BulletedListBlockKeys.type) level++;
    }
    final dashed = node.attributes[dashedKey] == true;
    return Container(
      constraints: BoxConstraints(minWidth: 26 * scale, minHeight: 22 * scale),
      padding: const EdgeInsets.only(right: 4),
      child: Center(
        child: Text(
          dashed ? '–' : _dots[level % _dots.length],
          style: NotesText.body.copyWith(color: color),
          textScaler: TextScaler.linear((dashed ? 1 : 0.5) * scale),
        ),
      ),
    );
  }
}

/// The Notes checklist circle: hollow when open, filled yellow with a white
/// check when done.
class _ChecklistCircle extends StatelessWidget {
  const _ChecklistCircle({required this.checked, required this.onTap, required this.colors});

  final bool checked;
  final VoidCallback? onTap;
  final NotesColors colors;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: checked,
      label: context.l10n.checklistItem,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(right: 10, top: 1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: checked ? colors.accent : null,
              border: Border.all(color: checked ? colors.accent : colors.tertiaryLabel, width: 1.5),
            ),
            child: checked
                ? const Icon(Icons.check_rounded, size: 15, color: Color(0xFFFFFFFF))
                : null,
          ),
        ),
      ),
    );
  }
}
