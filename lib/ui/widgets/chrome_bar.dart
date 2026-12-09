import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../note_actions.dart';
import '../search_screen.dart';
import 'bottom_bar.dart';

/// Route settings argument that marks a page as one that shows the fixed
/// search and New Note bar. [folderId] is where New Note creates its note;
/// null means the default folder.
class ChromeBarSpec {
  const ChromeBarSpec({this.folderId, this.showCompose = true});

  final String? folderId;
  final bool showCompose;
}

/// Tracks which page owns the fixed bottom bar, so the bar can stay still
/// while the pages push and pop under it.
class ChromeBarController extends NavigatorObserver {
  /// The bar of the top page, or null when that page has none.
  final spec = ValueNotifier<ChromeBarSpec?>(null);

  /// The modal search layer replaces the fixed bar while it is on screen.
  final searching = ValueNotifier(false);
  Route<dynamic>? _searchRoute;

  bool beginSearch(Route<dynamic> route) {
    if (_searchRoute != null) return false;
    _searchRoute = route;
    searching.value = true;
    return true;
  }

  void endSearch(Route<dynamic> route) {
    if (!identical(_searchRoute, route)) return;
    _searchRoute = null;
    searching.value = false;
  }

  int _hiders = 0;

  /// True while a page shows its own bottom bar in place of this one.
  final hidden = ValueNotifier<bool>(false);

  /// Called by [HideChromeBar] when a page asks the bar to step aside.
  void hide(bool value) {
    _hiders += value ? 1 : -1;
    hidden.value = _hiders > 0;
  }

  void _show(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    final arguments = route.settings.arguments;
    spec.value = arguments is ChromeBarSpec ? arguments : null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _show(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _show(newRoute);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _show(previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _show(previousRoute);
  }
}

/// The one controller the app uses.
final chromeBar = ChromeBarController();

/// Hides the fixed bar while [active], for a page that shows its own bar.
class HideChromeBar extends StatefulWidget {
  const HideChromeBar({super.key, required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<HideChromeBar> createState() => _HideChromeBarState();
}

class _HideChromeBarState extends State<HideChromeBar> {
  bool _applied = false;

  void _sync() {
    if (widget.active == _applied) return;
    _applied = widget.active;
    // The bar listens to this value while the tree builds.
    final applied = _applied;
    WidgetsBinding.instance.addPostFrameCallback((_) => chromeBar.hide(applied));
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(HideChromeBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    if (_applied) WidgetsBinding.instance.addPostFrameCallback((_) => chromeBar.hide(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Lays the fixed bar over the navigator [child].
class ChromeBarHost extends StatelessWidget {
  const ChromeBarHost({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom + 12;
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          left: 28,
          right: 28,
          bottom: bottom,
          child: ListenableBuilder(
            listenable: Listenable.merge([chromeBar.spec, chromeBar.hidden, chromeBar.searching]),
            builder: (context, _) {
              final spec = chromeBar.spec.value;
              final visible = spec != null && !chromeBar.hidden.value && !chromeBar.searching.value;
              return IgnorePointer(
                ignoring: !visible,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: visible ? 1 : 0),
                  duration: const Duration(milliseconds: 150),
                  builder: (context, opacity, child) =>
                      // A hidden bar leaves the tree. A shown bar skips the
                      // Opacity layer, which would keep its glass out of the
                      // shared backdrop read.
                      opacity == 0
                      ? const SizedBox.shrink()
                      : opacity == 1
                      ? child!
                      : Opacity(opacity: opacity, child: child),
                  // Focus nodes outside any route's focus scope break the reading-order sort
                  // at launch. Cmd/Ctrl-N and Cmd/Ctrl-F still cover keyboards.
                  child: ExcludeFocus(
                    excluding: true,
                    child: ExcludeSemantics(
                      excluding: !visible,
                      // Keeps the last folder while the bar fades out.
                      child: Material(
                        type: MaterialType.transparency,
                        // The search field and compose button read the
                        // page behind them once, together.
                        child: lg.GlassBackdropGroup(
                          child: SearchComposeBar(
                            onSearch: () => openSearch(navigator.currentContext!),
                            onCompose: spec?.showCompose == false
                                ? null
                                : () => createAndOpenNote(
                                    navigator.currentContext!,
                                    folderId: spec?.folderId,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
