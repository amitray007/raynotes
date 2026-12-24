import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../theme/tokens.dart';
import 'editor_commands.dart';
import 'find_in_note.dart';
import 'typo_fixes.dart';
import 'media_block.dart';

/// Editor text styles matching Notes: Title 28, Heading 22, Subheading 17
/// semibold, Body 17.
///
/// [scale] is the note's text size, [find] draws the hits of Find in Note, and
/// [typos] underlines the words it fixed.
EditorStyle notesEditorStyle(
  NotesColors colors, {
  TextSpanDecoratorForAttribute? links,
  FindController? find,
  TypoFixes? typos,
  double scale = 1,
  NoteFont font = NoteFont.inter,
  bool dark = false,
  TextDirection direction = TextDirection.ltr,
}) {
  final textConfig = TextStyleConfiguration(
    text: NotesText.body.copyWith(
      color: noteInk(colors),
      height: noteLineHeight,
      fontFamily: font.family,
    ),
    bold: const TextStyle(fontWeight: FontWeight.w700),
    href: TextStyle(
      color: colors.accent,
      decoration: TextDecoration.underline,
      decorationColor: colors.accent,
    ),
    code: TextStyle(fontFamily: 'monospace', backgroundColor: colors.fill),
    lineHeight: noteLineHeight,
    // Every line, first and last included, gets the full 26 pt box, so a
    // list marker centered in one line box sits on the middle of the text.
    applyHeightToFirstAscent: true,
    applyHeightToLastDescent: true,
  );
  // The leading margin comes from each block (see collapsible.dart), so
  // headings can draw their chevron in it.
  final padding = const EdgeInsetsDirectional.only(end: 20).resolve(direction);
  final decorator = _decorator(dark, links, find, typos);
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

/// Draws text colors for the theme, then links, then the find hits or fixed words.
TextSpanDecoratorForAttribute _decorator(
  bool dark,
  TextSpanDecoratorForAttribute? links,
  FindController? find,
  TypoFixes? typos,
) {
  return (context, node, index, text, before, after) {
    final colored = dark ? _recolor(text, before) : before;
    final span = links?.call(context, node, index, text, colored, after) ?? colored;
    final hits = find != null && find.hasMatches(node) ? find : null;
    final fixes = typos != null && typos.hasMarks(node) ? typos : null;
    if ((hits ?? fixes) == null || span is! TextSpan) return span;
    final inserts = node.delta!.whereType<TextInsert>();
    final offset = inserts.take(index).fold(0, (sum, op) => sum + op.length);
    return hits?.highlight(node, offset, span, const Color(0x66FFD60A), const Color(0xCCFF9500)) ??
        fixes!.decorate(context, node, offset, span);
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
  ImageBlockProvider? imageProvider,
  void Function(Node item)? onChecked,
}) {
  // No gap between blocks: Notes spaces paragraphs and list items exactly
  // like the wrapped lines inside them. An empty line keeps the size of its
  // own style, so the line and the caret do not jump when typing starts.
  final config = BlockComponentConfiguration(
    padding: (_) => EdgeInsets.zero,
    indentPadding: (node, direction) => direction == TextDirection.rtl
        ? const EdgeInsets.only(right: listIndent)
        : const EdgeInsets.only(left: listIndent),
    placeholderText: (_) => ' ',
    placeholderTextStyle: (_, {textSpan}) => TextStyle(color: colors.tertiaryLabel),
  );
  final listConfig = config.copyWith(
    textStyle: (_, {textSpan}) => const TextStyle(height: listLineHeight),
    placeholderTextStyle: (_, {textSpan}) =>
        TextStyle(color: colors.tertiaryLabel, height: listLineHeight),
  );
  return {
    ...standardBlockComponentBuilderMap,
    ImageBlockKeys.type: ImageBlockComponentBuilder(imageProvider: imageProvider),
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
        padding: (node) =>
            _tableRow(node) == null ? EdgeInsets.zero : const EdgeInsets.fromLTRB(4, 7, 4, 7),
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
        scale: editor.editorStyle.textScaleFactor,
      ),
      // No color here: a block style color would hide text colors.
      textStyleBuilder: (checked) => const TextStyle(),
    ),
    BulletedListBlockKeys.type: BulletedListBlockComponentBuilder(
      configuration: listConfig,
      iconBuilder: (context, node) =>
          _Bullet(node: node, color: noteInk(colors), scale: editor.editorStyle.textScaleFactor),
    ),
    NumberedListBlockKeys.type: NumberedListBlockComponentBuilder(
      configuration: listConfig,
      iconBuilder: (context, node, direction) => _ListMarker(
        scale: editor.editorStyle.textScaleFactor,
        // The number shares the first line's text style, so their baselines
        // match, and right-aligns so "9." and "10." line up.
        child: Align(
          alignment: AlignmentDirectional.topEnd,
          child: Padding(
            padding: EdgeInsetsDirectional.only(end: 6 * editor.editorStyle.textScaleFactor),
            child: Text(
              node.numberedListLabel,
              maxLines: 1,
              softWrap: false,
              style: editor.editorStyle.textStyleConfiguration.text.copyWith(
                height: listLineHeight,
              ),
              textScaler: TextScaler.linear(editor.editorStyle.textScaleFactor),
            ),
          ),
        ),
      ),
    ),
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
      configuration: config.copyWith(padding: (_) => const EdgeInsets.symmetric(vertical: 25)),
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

/// The space Notes puts under a title and a heading, measured from its frames.
EdgeInsets _headingPadding(int level) => switch (level) {
  1 => const EdgeInsets.only(bottom: 4.5),
  2 => const EdgeInsets.only(bottom: 7),
  _ => const EdgeInsets.symmetric(vertical: 3),
};

/// The iOS sizes, with tracking for Inter: its letters run wider than SF Pro,
/// so the SF tracking values would push a two-line title onto three lines.
TextStyle _headingStyle(int level, String? font) => (switch (level) {
  1 => NotesText.title1.copyWith(height: 37.5 / 28, letterSpacing: -0.5),
  2 => NotesText.title2.copyWith(height: 26 / 22, letterSpacing: -0.3),
  _ => NotesText.headline.copyWith(letterSpacing: -0.3),
}).copyWith(fontFamily: font);

/// Body text line height, measured from iOS 27 Notes: 26 pt lines for 17 pt
/// text, the same inside a wrapped line and between paragraphs.
const noteLineHeight = 26 / 17;

/// Bulleted and numbered lines sit closer together than body lines in Notes:
/// 24.2 pt apart.
const listLineHeight = 24.2 / 17;

/// Where the text of every list type starts, and how far each nesting level
/// moves it in. Measured from the Notes frames (text at 36 pt).
const listIndent = 36.0;

/// The center of a bullet or dash from the start of the list column.
const _markerCenter = 18.7;

/// How far below the middle of the line a bullet sits, to meet the x-height.
const _bulletDrop = -0.5;

/// The column in front of a list item: as wide as [listIndent] and one line
/// tall, so a centered marker sits on the middle of the first line.
class _ListMarker extends StatelessWidget {
  const _ListMarker({required this.scale, required this.child, this.lineHeight = listLineHeight});

  final double scale;
  final double lineHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: listIndent * scale,
    height: NotesText.body.fontSize! * lineHeight * scale,
    child: child,
  );
}

/// The bullet of a bulleted line: a dot, a ring, then a square by nesting
/// level, all the same size, or an en dash for a dashed line.
class _Bullet extends StatelessWidget {
  const _Bullet({required this.node, required this.color, required this.scale});

  final Node node;
  final Color color;
  final double scale;

  @override
  Widget build(BuildContext context) {
    var level = 0;
    for (var p = node.parent; p != null; p = p.parent) {
      if (p.type == BulletedListBlockKeys.type) level++;
    }
    return _ListMarker(
      scale: scale,
      child: CustomPaint(
        painter: _BulletPainter(
          shape: node.attributes[dashedKey] == true ? null : level % 3,
          color: color,
          scale: scale,
          rtl: Directionality.of(context) == TextDirection.rtl,
        ),
      ),
    );
  }
}

class _BulletPainter extends CustomPainter {
  const _BulletPainter({
    required this.shape,
    required this.color,
    required this.scale,
    required this.rtl,
  });

  /// 0 dot, 1 ring, 2 square, null en dash.
  final int? shape;
  final Color color;
  final double scale;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final x = rtl ? size.width - _markerCenter * scale : _markerCenter * scale;
    // The x-height middle sits just below the middle of the line box.
    final center = Offset(x, size.height / 2 + _bulletDrop * scale);
    final paint = Paint()..color = color;
    switch (shape) {
      case 0:
        canvas.drawCircle(center, 3.2 * scale, paint);
      case 1:
        canvas.drawCircle(
          center,
          2.8 * scale,
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 * scale,
        );
      case 2:
        canvas.drawRect(
          Rect.fromCenter(center: center, width: 5.4 * scale, height: 5.4 * scale),
          paint,
        );
      default:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: center, width: 9 * scale, height: 1.4 * scale),
            Radius.circular(0.7 * scale),
          ),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(_BulletPainter old) =>
      shape != old.shape || color != old.color || scale != old.scale || rtl != old.rtl;
}

/// The Notes checklist circle: hollow when open, filled yellow with a white
/// check when done. It sits at the start of the list column, centered on
/// the first line, and grows with the note's text size.
class _ChecklistCircle extends StatelessWidget {
  const _ChecklistCircle({
    required this.checked,
    required this.onTap,
    required this.colors,
    required this.scale,
  });

  final bool checked;
  final VoidCallback? onTap;
  final NotesColors colors;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final size = 22 * scale;
    return Semantics(
      checked: checked,
      label: context.l10n.checklistItem,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: _ListMarker(
          scale: scale,
          lineHeight: noteLineHeight,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: checked ? colors.accent : null,
                border: Border.all(
                  color: checked ? colors.accent : colors.tertiaryLabel,
                  width: 1.5 * scale,
                ),
              ),
              child: checked
                  ? Icon(Icons.check_rounded, size: 15 * scale, color: const Color(0xFFFFFFFF))
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
