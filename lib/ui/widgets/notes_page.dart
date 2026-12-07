import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../theme/tokens.dart';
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
    this.titleInset = NotesMetrics.gutter + 4,
  });

  final String title;
  final String? subtitle;
  final List<Widget> slivers;
  final Widget? leading;
  final List<Widget> trailing;
  final Widget? bottomBar;
  final bool showBack;
  final double titleInset;

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  final _scroll = ScrollController();
  final _collapsed = ValueNotifier(false);
  final _offset = ValueNotifier(0.0);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _collapsed.value = _scroll.offset > 44;
      _offset.value = _scroll.offset.clamp(0.0, 24.0);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _collapsed.dispose();
    _offset.dispose();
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
                icon: NotesIcons.back,
                label: 'Back',
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : null);
    const barTop = 8.0;
    return Scaffold(
      backgroundColor: colors.groupedBackground,
      body: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              SliverToBoxAdapter(
                child: SizedBox(height: padding.top + barTop + NotesMetrics.iconButton + 8),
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
            valueListenable: _offset,
            builder: (context, offset, _) => _TopEdge(
              fadeHeight: padding.top + barTop + NotesMetrics.iconButton + 12,
              scrolled: offset,
            ),
          ),
          Positioned(
            top: padding.top + barTop,
            left: NotesMetrics.gutter,
            right: NotesMetrics.gutter,
            child: SizedBox(
              height: NotesMetrics.iconButton,
              child: Row(
                children: [
                  ?leading,
                  Expanded(
                    child: ValueListenableBuilder(
                      valueListenable: _collapsed,
                      builder: (context, collapsed, _) => AnimatedOpacity(
                        opacity: collapsed ? 1 : 0,
                        duration: const Duration(milliseconds: 180),
                        child: _InlineTitle(title: widget.title, subtitle: widget.subtitle),
                      ),
                    ),
                  ),
                  ...widget.trailing,
                ],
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
      ),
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

/// The top edge over scrolled content. With transparency it is a progressive
/// blur, strong at the top and gone 60 dp down, plus a light fade. With
/// Reduce Transparency on it is the solid fade alone.
class _TopEdge extends StatelessWidget {
  const _TopEdge({required this.fadeHeight, required this.scrolled});

  final double fadeHeight;
  final double scrolled;

  static const _blurHeight = 60.0;
  static const _maxSigma = 14.0;

  @override
  Widget build(BuildContext context) {
    final solid = lg.GlassAccessibilityData.of(context).reduceTransparency;
    final blur = !solid && scrolled > 0;
    return Stack(
      children: [
        if (blur)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: _blurHeight,
            child: IgnorePointer(
              child: lg.ProgressiveBlur(maxSigma: _maxSigma * (scrolled / 24).clamp(0.0, 1.0)),
            ),
          ),
        _EdgeFade(height: fadeHeight, strength: blur ? 0.3 : 1),
      ],
    );
  }
}

/// The soft fade under floating bars that keeps scrolled content readable,
/// standing in for the iOS scroll edge effect.
class _EdgeFade extends StatelessWidget {
  const _EdgeFade({required this.height, this.strength = 1});

  final double height;

  /// 1 is a solid fade; less lets more of the content show.
  final double strength;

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
                background.withValues(alpha: strength),
                background.withValues(alpha: 0.85 * strength),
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
