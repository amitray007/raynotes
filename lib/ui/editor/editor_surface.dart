import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../theme/tokens.dart';

BorderSide editorOverlayBorder(BuildContext context) =>
    BorderSide(color: NotesColors.of(context).separator, width: 0.7);

Color editorOverlayColor(BuildContext context) {
  final colors = NotesColors.of(context);
  return Theme.of(context).brightness == Brightness.dark
      ? Color.alphaBlend(colors.fill, colors.cell)
      : colors.cell;
}

/// A reading surface for controls that float directly over note text.
class EditorSurface extends StatelessWidget {
  const EditorSurface({
    super.key,
    required this.child,
    this.radius = NotesMetrics.barRadius,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final double radius;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final shape = lg.LiquidRoundedSuperellipse(borderRadius: radius);
    final outline = shape.toOutlinedBorder();
    final reduced = lg.GlassAccessibilityData.of(context).reduceTransparency;
    final frosted = lg.GlassFrostedScope.maybeOf(context)?.overlays ?? false;
    if (reduced || frosted) {
      final fill = editorOverlayColor(context);
      return DecoratedBox(
        decoration: ShapeDecoration(
          color: reduced ? fill : null,
          shape: outline.copyWith(side: editorOverlayBorder(context)),
          gradient: reduced
              ? null
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [fill, Color.alphaBlend(const Color(0x08000000), fill)],
                ),
        ),
        child: Padding(padding: padding, child: child),
      );
    }

    return DecoratedBox(
      decoration: ShapeDecoration(color: editorOverlayColor(context), shape: outline),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(shape: outline.copyWith(side: editorOverlayBorder(context))),
        child: lg.GlassContainer(shape: shape, isOverlay: true, padding: padding, child: child),
      ),
    );
  }
}
