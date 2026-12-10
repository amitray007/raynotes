import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../theme/tokens.dart';

const overlayGlassQuality = lg.GlassQuality.standard;

Color? opaqueOverlayColor(BuildContext context) =>
    lg.GlassAccessibilityData.of(context).reduceTransparency ? NotesColors.of(context).cell : null;

/// A Liquid Glass surface for floating chrome: bars, panels and button wells.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = NotesMetrics.barRadius,
    this.padding = EdgeInsets.zero,
    this.showEdge = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsets padding;
  final bool showEdge;

  @override
  Widget build(BuildContext context) {
    final shape = lg.LiquidRoundedSuperellipse(borderRadius: radius);
    final glass = lg.GlassContainer(shape: shape, padding: padding, child: child);
    return showEdge ? _lightChromeEdge(context, shape.toOutlinedBorder(), glass) : glass;
  }
}

/// A round glass button holding one icon, 44 points like iOS bar buttons.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.label,
    this.filled = false,
    this.showEdge = false,
    this.size = NotesMetrics.iconButton,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String label;

  /// The yellow Done style used while editing.
  final bool filled;

  final double size;
  final bool showEdge;

  @override
  Widget build(BuildContext context) {
    final button = lg.GlassIconButton(
      icon: Icon(icon),
      iconSize: 22,
      size: size,
      // The package already scales and glows the button on press.
      interactionScale: 0.96,
      onPressed: onPressed,
      semanticLabel: label,
      style: filled ? lg.GlassButtonStyle.prominent : lg.GlassButtonStyle.filled,
    );
    return showEdge ? _lightChromeEdge(context, const CircleBorder(), button) : button;
  }
}

Widget _lightChromeEdge(BuildContext context, OutlinedBorder shape, Widget child) {
  if (lg.GlassTheme.brightnessOf(context) == Brightness.dark) return child;
  return DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: ShapeDecoration(
      shape: shape.copyWith(side: const BorderSide(color: Color(0x403C3C43), width: 0.7)),
    ),
    child: child,
  );
}

/// Several actions in one glass capsule, like the iOS 27 trailing bar group.
class GlassButtonGroup extends StatelessWidget {
  const GlassButtonGroup({super.key, required this.children, this.endInset = 4});

  final List<Widget> children;
  final double endInset;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: NotesMetrics.iconButton,
      child: GlassSurface(
        radius: NotesMetrics.iconButton / 2,
        padding: EdgeInsetsDirectional.only(
          start: 4,
          end: endInset,
        ).resolve(Directionality.of(context)),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

/// A bare icon inside a [GlassButtonGroup].
class BarIcon extends StatelessWidget {
  const BarIcon({super.key, required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: PressScale(
        onPressed: onPressed,
        child: SizedBox(
          width: 40,
          height: NotesMetrics.iconButton,
          child: Icon(
            icon,
            size: 22,
            color: onPressed == null ? colors.tertiaryLabel : colors.label,
          ),
        ),
      ),
    );
  }
}

/// A text button inside a glass capsule, such as "Edit".
class GlassTextButton extends StatelessWidget {
  const GlassTextButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: PressScale(
        onPressed: onPressed,
        child: SizedBox(
          height: NotesMetrics.iconButton,
          child: GlassSurface(
            radius: NotesMetrics.iconButton / 2,
            showEdge: true,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: NotesText.body.copyWith(color: NotesColors.of(context).label),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shrinks slightly while pressed, like iOS 26 glass controls. Scale only:
/// an opacity fade would add a save layer over glass on every press.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, required this.onPressed});

  final Widget child;
  final VoidCallback? onPressed;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set(bool down) {
    if (widget.onPressed != null && _down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onPressed,
      child: AnimatedScale(
        scale: _down && !MediaQuery.disableAnimationsOf(context) ? 0.96 : 1,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Icons used across the app, kept in one place so the set stays consistent.
abstract final class NotesIcons {
  static IconData back(BuildContext context) => Directionality.of(context) == TextDirection.rtl
      ? CupertinoIcons.chevron_right
      : CupertinoIcons.chevron_back;
  static const more = CupertinoIcons.ellipsis;
  static const compose = CupertinoIcons.square_pencil;
  static const search = CupertinoIcons.search;
  static const folder = CupertinoIcons.folder;
  static const newFolder = CupertinoIcons.folder_badge_plus;
  static const trash = CupertinoIcons.trash;
  static const pin = CupertinoIcons.pin;
  static const pinSlash = CupertinoIcons.pin_slash;
  static const share = CupertinoIcons.share;
  static const checklist = CupertinoIcons.checkmark_circle;
  static const table = CupertinoIcons.table;
  static const done = CupertinoIcons.checkmark_alt;
  static const undo = CupertinoIcons.arrow_uturn_left;
  static const redo = CupertinoIcons.arrow_uturn_right;
  static const settings = CupertinoIcons.gear;
  static const tag = CupertinoIcons.number;
  static IconData forward(BuildContext context) => Directionality.of(context) == TextDirection.rtl
      ? CupertinoIcons.chevron_left
      : CupertinoIcons.chevron_forward;
  static const chevronDown = CupertinoIcons.chevron_down;
  static const close = CupertinoIcons.xmark;
  static const move = CupertinoIcons.folder;
  static const recover = CupertinoIcons.arrow_uturn_left;
  static const allNotes = CupertinoIcons.tray_full;
  static const keyboardDown = CupertinoIcons.keyboard_chevron_compact_down;
  static const sync = CupertinoIcons.arrow_2_circlepath;
}
