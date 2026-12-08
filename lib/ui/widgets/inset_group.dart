import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../theme/tokens.dart';
import 'glass.dart';

class SettingsGroupSpacing extends InheritedWidget {
  const SettingsGroupSpacing({super.key, required super.child});

  @override
  bool updateShouldNotify(SettingsGroupSpacing oldWidget) => false;
}

/// An iOS inset grouped section: rounded card, hairline separators, optional
/// header and footer.
class InsetGroup extends StatelessWidget {
  const InsetGroup({
    super.key,
    required this.children,
    this.header,
    this.footer,
    this.separatorIndent = 56,
    this.separatorEndIndent = 16,
  });

  final List<Widget> children;
  final Widget? header;
  final String? footer;
  final double separatorIndent;
  final double separatorEndIndent;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        NotesMetrics.gutter,
        0,
        NotesMetrics.gutter,
        context.dependOnInheritedWidgetOfExactType<SettingsGroupSpacing>() == null ? 20 : 30,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          ClipRRect(
            borderRadius: BorderRadius.circular(NotesMetrics.groupRadius),
            child: ColoredBox(
              color: colors.cell,
              child: Column(
                children: [
                  for (final (index, child) in children.indexed) ...[
                    Stack(
                      children: [
                        child,
                        if (index > 0)
                          PositionedDirectional(
                            top: 0,
                            start: separatorIndent,
                            end: separatorEndIndent,
                            child: const InsetDivider(),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(
                footer!,
                style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
              ),
            ),
        ],
      ),
    );
  }
}

/// Shares the page background and clips the exposed part of a swiped row.
class SwipeRow extends StatelessWidget {
  const SwipeRow({
    super.key,
    this.groupTag,
    this.startActionPane,
    this.endActionPane,
    required this.child,
  });

  final String? groupTag;
  final ActionPane? startActionPane;
  final ActionPane? endActionPane;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: NotesColors.of(context).groupedBackground,
      child: Slidable(
        groupTag: groupTag,
        startActionPane: startActionPane,
        endActionPane: endActionPane,
        child: Builder(
          builder: (context) {
            final controller = Slidable.of(context)!;
            return AnimatedBuilder(
              animation: controller.animation,
              child: child,
              builder: (context, child) {
                final ratio = controller.ratio;
                final progress = (ratio.abs() * 8).clamp(0.0, 1.0);
                final tint = dark ? const Color(0x2A7E7E80) : const Color(0x1A000031);
                return ClipRRect(
                  clipBehavior: ratio == 0 ? Clip.none : Clip.antiAlias,
                  clipper: _SwipeClip(ratio, progress * NotesMetrics.groupRadius),
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(color: tint.withValues(alpha: tint.a * progress)),
                    child: child,
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _SwipeClip extends CustomClipper<RRect> {
  const _SwipeClip(this.ratio, this.radius);
  final double ratio;
  final double radius;

  @override
  RRect getClip(Size size) {
    // The Slidable already translates the whole row. Round both visible ends.
    final offset = ratio * size.width;
    final visible = Rect.fromLTRB(
      (-offset).clamp(0.0, size.width),
      0,
      (size.width - offset).clamp(0.0, size.width),
      size.height,
    );
    return RRect.fromRectAndRadius(visible, Radius.circular(radius));
  }

  @override
  bool shouldReclip(_SwipeClip oldClipper) =>
      ratio != oldClipper.ratio || radius != oldClipper.radius;
}

class InsetDivider extends StatelessWidget {
  const InsetDivider({super.key});
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 0.8,
    child: ColoredBox(
      color: Theme.of(context).brightness == Brightness.light
          ? const Color(0xFFE7E7E8)
          : const Color(0xFF38383B),
    ),
  );
}

/// A label above an inset group in Settings.
class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: NotesText.footnote.copyWith(color: NotesColors.of(context).secondaryLabel),
      ),
    ),
  );
}

/// A section title such as "Pinned" or "Today", with an optional collapse chevron.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.collapsed,
    this.onToggle,
    this.padding = const EdgeInsets.fromLTRB(4, 8, 4, 8),
  });

  final String title;
  final EdgeInsets padding;
  final bool? collapsed;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onToggle,
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: NotesText.title3.copyWith(color: colors.label)),
              ),
            ),
            if (collapsed != null)
              AnimatedRotation(
                turns: collapsed! ? -0.25 : 0,
                duration: const Duration(milliseconds: 200),
                child: Icon(
                  NotesIcons.chevronDown,
                  size: 16,
                  color: Theme.of(context).brightness == Brightness.light
                      ? const Color(0xFF7F7F85)
                      : const Color(0xFF94949A),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A tappable row with a leading icon, title, trailing value and chevron.
class ListRow extends StatefulWidget {
  const ListRow({
    super.key,
    required this.title,
    this.icon,
    this.leading,
    this.iconColor,
    this.indent = 0,
    this.value,
    this.onTap,
    this.chevron = true,
    this.titleColor,
    this.subtitle,
    this.trailing,
  }) : assert(icon == null || leading == null);

  final String title;
  final IconData? icon;
  final Color? iconColor;

  /// A custom leading widget (folder glyph, settings tile) at its own size.
  final Widget? leading;
  final double indent;
  final String? value;
  final VoidCallback? onTap;
  final bool chevron;
  final Color? titleColor;
  final String? subtitle;
  final Widget? trailing;

  @override
  State<ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<ListRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final settings = context.dependOnInheritedWidgetOfExactType<SettingsGroupSpacing>() != null;
    final maxLines = settings ? 2 : 1;
    final verticalPadding = widget.leading == null ? 10.0 : 4.0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null ? null : (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        color: _pressed ? colors.cellPressed : colors.cell,
        constraints: BoxConstraints(
          minHeight: widget.subtitle == null ? NotesMetrics.rowHeight : 70,
        ),
        padding: EdgeInsetsDirectional.fromSTEB(
          16 + widget.indent,
          verticalPadding,
          16,
          verticalPadding,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              if (widget.leading != null) ...[widget.leading!, const SizedBox(width: 12)],
              if (widget.icon != null) ...[
                SizedBox(
                  width: 28,
                  child: Icon(widget.icon, size: 24, color: widget.iconColor ?? colors.accent),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      style: NotesText.body.copyWith(color: widget.titleColor ?? colors.label),
                      maxLines: maxLines,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (widget.subtitle != null)
                      Text(
                        widget.subtitle!,
                        style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                      ),
                  ],
                ),
              ),
              if (widget.value != null)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.47),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: Text(
                      widget.value!,
                      maxLines: maxLines,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: NotesText.body.copyWith(
                        color: Theme.of(context).brightness == Brightness.light
                            ? const Color(0xFF848488)
                            : const Color(0xFF9E9EA6),
                      ),
                    ),
                  ),
                ),
              ?widget.trailing,
              if (widget.chevron && widget.onTap != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 8),
                  child: Icon(
                    NotesIcons.forward(context),
                    size: 16,
                    color: Theme.of(context).brightness == Brightness.light
                        ? const Color(0xFFBFBFC1)
                        : const Color(0xFF616165),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
