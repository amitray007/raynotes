import 'package:flutter/widgets.dart';

/// Opts a subtree into vector frosted glass, which needs no backdrop read.
class GlassFrostedScope extends InheritedWidget {
  /// Configures the surfaces that can use the static fill.
  const GlassFrostedScope({
    required this.chrome,
    this.overlays = false,
    required super.child,
    super.key,
  });

  /// Uses the static fill for adaptive glass chrome.
  final bool chrome;

  /// Uses the static fill for menu and dialog platters.
  final bool overlays;

  /// Watches the nearest frosted glass configuration, if present.
  static GlassFrostedScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassFrostedScope>();

  @override
  bool updateShouldNotify(GlassFrostedScope oldWidget) =>
      chrome != oldWidget.chrome || overlays != oldWidget.overlays;
}
