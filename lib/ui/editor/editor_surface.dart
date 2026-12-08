import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../theme/tokens.dart';
import '../widgets/action_menu.dart';
import '../widgets/dialogs.dart';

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

/// Keeps the document selection alive while a menu holds keyboard focus.
class EditorActionMenu<T> extends StatefulWidget {
  const EditorActionMenu({
    super.key,
    required this.actions,
    required this.onSelected,
    required this.builder,
    this.header = const [],
    this.keepFocus = true,
    this.onOpen,
  });

  final List<MenuAction<T>> actions;
  final List<MenuAction<T>> header;
  final ValueChanged<T> onSelected;
  final Widget Function(BuildContext, VoidCallback) builder;
  final bool keepFocus;
  final VoidCallback? onOpen;

  @override
  State<EditorActionMenu<T>> createState() => _EditorActionMenuState<T>();
}

class _EditorActionMenuState<T> extends State<EditorActionMenu<T>> {
  bool _holdingFocus = false;

  void _open() {
    if (widget.keepFocus && !_holdingFocus) {
      _holdingFocus = true;
      keepEditorFocusNotifier.increase();
    }
    widget.onOpen?.call();
  }

  void _close() {
    if (!_holdingFocus) return;
    _holdingFocus = false;
    keepEditorFocusNotifier.decrease();
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ActionMenu<T>(
    border: editorOverlayBorder(context),
    surfaceColor: editorOverlayColor(context),
    actions: widget.actions,
    header: widget.header,
    onOpen: _open,
    onClose: _close,
    onSelected: widget.onSelected,
    builder: widget.builder,
  );
}
