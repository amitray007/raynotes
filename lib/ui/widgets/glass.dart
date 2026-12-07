import 'dart:ui';

import 'package:flutter/cupertino.dart';

import '../../theme/tokens.dart';

/// A blurred, translucent surface: the Liquid Glass material of iOS 26 and 27
/// bars and buttons, without the lens refraction.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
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
    final colors = NotesColors.of(context);
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: const [
          BoxShadow(color: Color(0x14000000), blurRadius: 24, offset: Offset(0, 8)),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.glass,
              borderRadius: shape,
              border: Border.all(color: colors.glassBorder, width: 0.5),
            ),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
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
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String label;

  /// The yellow Done style used while editing.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final glyph = Icon(icon, size: 22, color: filled ? const Color(0xFFFFFFFF) : colors.label);
    return Semantics(
      button: true,
      label: label,
      child: PressScale(
        onPressed: onPressed,
        child: SizedBox.square(
          dimension: NotesMetrics.iconButton,
          child: filled
              ? DecoratedBox(
                  decoration: BoxDecoration(color: colors.accent, shape: BoxShape.circle),
                  child: Center(child: glyph),
                )
              : GlassSurface(
                  radius: NotesMetrics.iconButton / 2,
                  child: Center(child: glyph),
                ),
        ),
      ),
    );
  }
}

/// Several actions in one glass capsule, like the iOS 27 trailing bar group.
class GlassButtonGroup extends StatelessWidget {
  const GlassButtonGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: NotesMetrics.iconButton,
      child: GlassSurface(
        radius: NotesMetrics.iconButton / 2,
        padding: const EdgeInsets.symmetric(horizontal: 4),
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
    return PressScale(
      onPressed: onPressed,
      child: SizedBox(
        height: NotesMetrics.iconButton,
        child: GlassSurface(
          radius: NotesMetrics.iconButton / 2,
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
    );
  }
}

/// Shrinks slightly while pressed, like iOS 26 glass controls.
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
        scale: _down ? 0.92 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: _down ? 0.7 : 1,
          duration: const Duration(milliseconds: 120),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Icons used across the app, kept in one place so the set stays consistent.
abstract final class NotesIcons {
  static const back = CupertinoIcons.chevron_back;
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
  static const chevron = CupertinoIcons.chevron_forward;
  static const chevronDown = CupertinoIcons.chevron_down;
  static const close = CupertinoIcons.xmark;
  static const move = CupertinoIcons.folder;
  static const recover = CupertinoIcons.arrow_uturn_left;
  static const allNotes = CupertinoIcons.tray_full;
  static const keyboardDown = CupertinoIcons.keyboard_chevron_compact_down;
  static const sync = CupertinoIcons.arrow_2_circlepath;
}
