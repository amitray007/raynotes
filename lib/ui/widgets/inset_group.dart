import 'package:flutter/material.dart';

import '../../theme/tokens.dart';
import 'glass.dart';

/// An iOS inset grouped section: rounded card, hairline separators, optional
/// header and footer.
class InsetGroup extends StatelessWidget {
  const InsetGroup({
    super.key,
    required this.children,
    this.header,
    this.footer,
    this.separatorIndent = 56,
    this.separatorEndIndent = 0,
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
      padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 0, NotesMetrics.gutter, 20),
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
                    if (index > 0)
                      Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: separatorIndent,
                          end: separatorEndIndent,
                        ),
                        child: Container(height: 0.5, color: colors.separator),
                      ),
                    child,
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

/// A section title such as "Pinned" or "Today", with an optional collapse chevron.
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.collapsed, this.onToggle});

  final String title;
  final bool? collapsed;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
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
                child: Icon(NotesIcons.chevronDown, size: 18, color: colors.accent),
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
  final Widget? trailing;

  @override
  State<ListRow> createState() => _ListRowState();
}

class _ListRowState extends State<ListRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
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
        constraints: const BoxConstraints(minHeight: NotesMetrics.rowHeight),
        padding: EdgeInsetsDirectional.fromSTEB(
          16 + widget.indent,
          verticalPadding,
          16,
          verticalPadding,
        ),
        child: Row(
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
              child: Text(
                widget.title,
                style: NotesText.body.copyWith(color: widget.titleColor ?? colors.label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (widget.value != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  widget.value!,
                  style: NotesText.body.copyWith(color: colors.secondaryLabel),
                ),
              ),
            ?widget.trailing,
            if (widget.chevron && widget.onTap != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(NotesIcons.chevron, size: 16, color: colors.tertiaryLabel),
              ),
          ],
        ),
      ),
    );
  }
}
