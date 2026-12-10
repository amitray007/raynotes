import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import 'desktop_list_scrollbar.dart';
import 'glass.dart';

/// A page with floating glass bar buttons, an iOS large title that hands off
/// to a small centered title on scroll, and an optional floating bottom bar.
class NotesPage extends StatefulWidget {
  const NotesPage({
    super.key,
    required this.title,
    required this.slivers,
    this.subtitle,
    this.leading,
    this.trailing = const [],
    this.bottomBar,
    this.showBack = true,
    this.showDesktopScrollbar = false,
    this.scrollCacheExtent,
    this.titleInset = NotesMetrics.gutter + 4,
    this.titleTopSpacing = 8,
  });

  final String title;
  final String? subtitle;
  final List<Widget> slivers;
  final Widget? leading;
  final List<Widget> trailing;
  final Widget? bottomBar;
  final bool showBack;
  final bool showDesktopScrollbar;
  final ScrollCacheExtent? scrollCacheExtent;
  final double titleInset;
  final double titleTopSpacing;

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  final _scroll = ScrollController();
  final _collapsed = ValueNotifier(false);
  final _contentUnderBar = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _collapsed.value = _scroll.offset > 44;
      // The leading spacer occupies the whole header at rest.
      _contentUnderBar.value = _scroll.offset > 0;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _collapsed.dispose();
    _contentUnderBar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final padding = MediaQuery.paddingOf(context);
    final canPop = widget.showBack && Navigator.of(context).canPop();
    final leading =
        widget.leading ??
        (canPop
            ? GlassIconButton(
                icon: NotesIcons.back(context),
                label: context.l10n.back,
                showEdge: true,
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : null);
    const barTop = 8.0;
    final body = Stack(
      children: [
        CustomScrollView(
          controller: _scroll,
          scrollCacheExtent: widget.scrollCacheExtent,
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(
                height: padding.top + barTop + NotesMetrics.iconButton + widget.titleTopSpacing,
              ),
            ),
            SliverToBoxAdapter(
              child: _LargeTitle(
                title: widget.title,
                subtitle: widget.subtitle,
                inset: widget.titleInset,
              ),
            ),
            ...widget.slivers,
            SliverToBoxAdapter(child: SizedBox(height: padding.bottom + 120)),
          ],
        ),
        ValueListenableBuilder(
          valueListenable: _contentUnderBar,
          child: _EdgeFade(height: padding.top + barTop + NotesMetrics.iconButton + 12),
          builder: (context, contentUnderBar, fade) =>
              _TopEdge(contentUnderBar: contentUnderBar, fade: fade!),
        ),
        Positioned(
          top: padding.top + barTop,
          left: NotesMetrics.gutter,
          right: NotesMetrics.gutter,
          child: SizedBox(
            height: NotesMetrics.iconButton,
            // The top buttons read the page behind them once, together.
            child: lg.GlassBackdropGroup(
              child: Row(
                children: [
                  ?leading,
                  Expanded(
                    child: ValueListenableBuilder(
                      valueListenable: _collapsed,
                      builder: (context, collapsed, _) => AnimatedOpacity(
                        opacity: collapsed ? 1 : 0,
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        child: _InlineTitle(title: widget.title, subtitle: widget.subtitle),
                      ),
                    ),
                  ),
                  ...widget.trailing,
                ],
              ),
            ),
          ),
        ),
        if (widget.bottomBar != null)
          Positioned(
            left: NotesMetrics.gutter,
            right: NotesMetrics.gutter,
            bottom: padding.bottom + 12,
            child: widget.bottomBar!,
          ),
      ],
    );
    return Scaffold(
      backgroundColor: colors.groupedBackground,
      body: widget.showDesktopScrollbar
          ? DesktopListScrollbar(controller: _scroll, child: body)
          : body,
    );
  }
}

class _LargeTitle extends StatelessWidget {
  const _LargeTitle({required this.title, this.subtitle, required this.inset});
  final double inset;

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 4, NotesMetrics.gutter, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: NotesText.largeTitle.copyWith(color: colors.label),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (subtitle != null)
            Text(subtitle!, style: NotesText.subheadline.copyWith(color: colors.secondaryLabel)),
        ],
      ),
    );
  }
}

class _InlineTitle extends StatelessWidget {
  const _InlineTitle({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          title,
          style: NotesText.headline.copyWith(color: colors.label),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (subtitle != null)
          Text(
            subtitle!,
            style: NotesText.caption.copyWith(color: colors.secondaryLabel),
            maxLines: 1,
          ),
      ],
    );
  }
}

/// Uses one small, fixed blur when content passes beneath the header.
class _TopEdge extends StatelessWidget {
  const _TopEdge({required this.contentUnderBar, required this.fade});

  final bool contentUnderBar;
  final Widget fade;

  static final _blur = ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5);

  @override
  Widget build(BuildContext context) {
    final reduced = lg.GlassAccessibilityData.of(context).reduceTransparency;
    final frosted = lg.GlassFrostedScope.maybeOf(context)?.chrome ?? false;
    final useBlur = contentUnderBar && !reduced && !frosted;
    return Stack(
      children: [
        if (useBlur)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 44,
            child: IgnorePointer(
              child: ClipRect(
                child: BackdropFilter(filter: _blur, child: const SizedBox.expand()),
              ),
            ),
          ),
        fade,
      ],
    );
  }
}

/// The soft fade under floating bars that keeps scrolled content readable,
/// standing in for the iOS scroll edge effect.
class _EdgeFade extends StatelessWidget {
  const _EdgeFade({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final background = NotesColors.of(context).groupedBackground;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                background,
                background.withValues(alpha: 0.85),
                background.withValues(alpha: 0),
              ],
              stops: const [0, 0.6, 1],
            ),
          ),
        ),
      ),
    );
  }
}
