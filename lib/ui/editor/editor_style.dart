import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../theme/tokens.dart';
import '../widgets/note_photo_image.dart';
import 'collapsible.dart' show blockGutter;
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
}) {
  final textConfig = TextStyleConfiguration(
    text: NotesText.body.copyWith(color: colors.label, height: 1.35, fontFamily: font.family),
    bold: const TextStyle(fontWeight: FontWeight.w700),
    href: TextStyle(
      color: colors.accent,
      decoration: TextDecoration.underline,
      decorationColor: colors.accent,
    ),
    code: TextStyle(fontFamily: 'monospace', backgroundColor: colors.fill),
    lineHeight: 1.35,
  );
  // The left margin comes from each block (see collapsible.dart), so
  // headings can draw their chevron in it.
  const padding = EdgeInsets.only(right: 20);
  final decorator = _decorator(dark, links, find);
  // The web build behaves like a desktop editor (mouse selection, hover).
  return kIsWeb
      ? EditorStyle.desktop(
          padding: padding,
          cursorColor: colors.accent,
          selectionColor: colors.selection,
          textStyleConfiguration: textConfig,
          textSpanDecorator: decorator,
          textScaleFactor: scale,
        )
      : EditorStyle.mobile(
          padding: padding,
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

Map<String, BlockComponentBuilder> notesBlockBuilders(
  NotesColors colors, {
  required EditorState editor,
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
      menuBuilder: (_, _, _, _, _, _) => const SizedBox.shrink(),
    ),
    ParagraphBlockKeys.type: ParagraphBlockComponentBuilder(
      configuration: config.copyWith(
        textStyle: (node, {textSpan}) => node.attributes['monostyled'] == true
            ? TextStyle(fontFamily: 'monospace', fontSize: 15, color: colors.label)
            : const TextStyle(),
      ),
    ),
    HeadingBlockKeys.type: HeadingBlockComponentBuilder(
      configuration: config.copyWith(
        padding: (node) => _headingPadding(node.attributes[HeadingBlockKeys.level] as int? ?? 1),
        placeholderText: (node) => node.path.equals([0]) ? 'Title' : ' ',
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
          _Bullet(node: node, color: colors.label, scale: editor.editorStyle.textScaleFactor),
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

EdgeInsets _headingPadding(int level) => EdgeInsets.only(top: level == 1 ? 4 : 10, bottom: 4);

TextStyle _headingStyle(int level, String? font) => (switch (level) {
  1 => NotesText.title1,
  2 => NotesText.title2,
  _ => NotesText.headline,
}).copyWith(fontFamily: font);

/// Paints a bounded, read-only excerpt while the editable document mounts.
class NoteEntrancePreview extends StatelessWidget {
  const NoteEntrancePreview({
    super.key,
    required this.note,
    required this.scale,
    required this.header,
  });

  final Note note;
  final double scale;
  final Widget header;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final root = note.document['document'];
    final blocks = root is Map && root['children'] is List ? root['children'] as List : const [];
    final lines = <Widget>[];
    int? folded;
    for (final block in blocks.take(24)) {
      if (block is! Map || block['data'] is! Map) continue;
      final data = block['data'] as Map;
      final type = block['type'];
      final level = type == HeadingBlockKeys.type
          ? (switch (data[HeadingBlockKeys.level]) {
              final int value => value,
              _ => 1,
            })
          : null;
      if (level != null && folded != null && level <= folded) folded = null;
      if (folded != null) continue;
      if (level != null && data[collapsedKey] == true) folded = level;
      final delta = data['delta'];
      if (delta is! List) continue;
      final style = level != null
          ? _headingStyle(level, note.font.family)
          : NotesText.body.copyWith(
              height: 1.35,
              fontFamily: data['monostyled'] == true ? 'monospace' : note.font.family,
              fontSize: data['monostyled'] == true ? 15 : null,
            );
      final text = Text(
        _excerpt(delta),
        style: style.copyWith(color: colors.label),
        textScaler: TextScaler.linear(scale),
        maxLines: 24,
        overflow: TextOverflow.clip,
      );
      final padding = level == null
          ? const EdgeInsets.symmetric(vertical: 3)
          : _headingPadding(level);
      lines.add(
        Padding(
          padding: padding.copyWith(left: blockGutter, right: 20),
          child: type != TodoListBlockKeys.type
              ? text
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ChecklistCircle(
                      checked: data[TodoListBlockKeys.checked] == true,
                      onTap: null,
                      colors: colors,
                    ),
                    Expanded(child: text),
                  ],
                ),
        ),
      );
    }
    return IgnorePointer(
      child: ListView(
        primary: false,
        scrollCacheExtent: const ScrollCacheExtent.pixels(0),
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [
          header,
          if (readPageCover(note.document) case final cover?) NoteCoverImage(cover),
          if (lines.isEmpty && note.title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: blockGutter),
              child: Text(
                note.title,
                style: _headingStyle(1, note.font.family).copyWith(color: colors.label),
                textScaler: TextScaler.linear(scale),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            )
          else
            ...lines,
        ],
      ),
    );
  }

  static String _excerpt(List delta) {
    var remaining = 1024;
    final buffer = StringBuffer();
    for (final operation in delta.take(64)) {
      if (operation is! Map || operation['insert'] is! String) continue;
      final text = operation['insert'] as String;
      if (text.length > remaining) {
        buffer.write(text.substring(0, remaining));
        break;
      }
      buffer.write(text);
      remaining -= text.length;
      if (remaining == 0) break;
    }
    return buffer.isEmpty ? ' ' : buffer.toString();
  }
}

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
      label: 'Checklist item',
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
