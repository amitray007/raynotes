import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// Editor text styles matching Notes: Title 28, Heading 22, Subheading 17
/// semibold, Body 17.
EditorStyle notesEditorStyle(NotesColors colors, {TextSpanDecoratorForAttribute? links}) {
  final textConfig = TextStyleConfiguration(
    text: NotesText.body.copyWith(color: colors.label, height: 1.35),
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
  // The web build behaves like a desktop editor (mouse selection, hover).
  return kIsWeb
      ? EditorStyle.desktop(
          padding: padding,
          cursorColor: colors.accent,
          selectionColor: colors.selection,
          textStyleConfiguration: textConfig,
          textSpanDecorator: links,
        )
      : EditorStyle.mobile(
          padding: padding,
          cursorColor: colors.accent,
          dragHandleColor: colors.accent,
          selectionColor: colors.selection,
          textStyleConfiguration: textConfig,
          textSpanDecorator: links,
          magnifierSize: const Size(96, 48),
        );
}

Map<String, BlockComponentBuilder> notesBlockBuilders(NotesColors colors) {
  final config = BlockComponentConfiguration(
    padding: (_) => const EdgeInsets.symmetric(vertical: 3),
    placeholderText: (_) => ' ',
    placeholderTextStyle: (_, {textSpan}) => NotesText.body.copyWith(color: colors.tertiaryLabel),
  );
  return {
    ...standardBlockComponentBuilderMap,
    ParagraphBlockKeys.type: ParagraphBlockComponentBuilder(
      configuration: config.copyWith(
        textStyle: (node, {textSpan}) => node.attributes['monostyled'] == true
            ? TextStyle(fontFamily: 'monospace', fontSize: 15, color: colors.label)
            : const TextStyle(),
      ),
    ),
    HeadingBlockKeys.type: HeadingBlockComponentBuilder(
      configuration: config.copyWith(
        padding: (node) => EdgeInsets.only(
          top: (node.attributes[HeadingBlockKeys.level] as int? ?? 1) == 1 ? 4 : 10,
          bottom: 4,
        ),
        placeholderText: (node) => node.path.equals([0]) ? 'Title' : ' ',
      ),
      textStyleBuilder: (level) => switch (level) {
        1 => NotesText.title1.copyWith(color: colors.label),
        2 => NotesText.title2.copyWith(color: colors.label),
        _ => NotesText.headline.copyWith(color: colors.label, fontSize: 17),
      },
    ),
    TodoListBlockKeys.type: TodoListBlockComponentBuilder(
      configuration: config,
      iconBuilder: (context, node, onCheck) => _ChecklistCircle(
        checked: node.attributes[TodoListBlockKeys.checked] == true,
        onTap: onCheck,
        colors: colors,
      ),
      textStyleBuilder: (checked) => TextStyle(color: colors.label),
    ),
    BulletedListBlockKeys.type: BulletedListBlockComponentBuilder(configuration: config),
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

/// The Notes checklist circle: hollow when open, filled yellow with a white
/// check when done.
class _ChecklistCircle extends StatelessWidget {
  const _ChecklistCircle({required this.checked, required this.onTap, required this.colors});

  final bool checked;
  final VoidCallback onTap;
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
