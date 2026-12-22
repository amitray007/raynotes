import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../src/renderer/liquid_glass_renderer.dart';
import '../../src/widgets/overlays/modal_theme_capture.dart';
import '../../theme/glass_theme.dart';
import '../../theme/glass_theme_helpers.dart';
import '../../types/glass_quality.dart';
import '../../types/glass_style.dart';
import '../../types/glass_surface_style.dart';
import '../containers/glass_container.dart';
import '../shared/glass_accessibility_scope.dart';
import '../shared/glass_frosted_scope.dart';
import '../shared/glass_focus_region.dart';
import '../shared/glass_interaction_state_mixin.dart';
import 'glass_menu_item.dart';

/// Position of the action icon relative to its label in a [GlassContextMenuAction].
enum GlassContextMenuIconPosition {
  /// Icon is positioned on the trailing edge (Apple iOS standard for context menus).
  trailing,

  /// Icon is positioned on the leading edge.
  leading,
}

/// A context menu row that holds several actions side by side.
///
/// A finger that slides over the menu picks one of them. The row reads
/// [hoveredOf] to highlight it.
abstract interface class GlassContextMenuActionGroup implements Widget {
  /// The action at [position], measured from the leading top corner of a row of
  /// [size], or null when no action is there.
  int? indexAt(Offset position, Size size);

  /// Runs the action at [index].
  void select(int index);

  /// The index under a sliding finger in the enclosing group, or null.
  static int? hoveredOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ActionGroupHover>()?.index;
}

class _ActionGroupHover extends InheritedWidget {
  const _ActionGroupHover({required this.index, required super.child});

  final int? index;

  @override
  bool updateShouldNotify(_ActionGroupHover oldWidget) =>
      index != oldWidget.index;
}

/// An interactive context menu action with authentic iOS liquid glass styling,
/// providing direct parity with SwiftUI's `Button` within a `.contextMenu()`.
///
/// Features:
/// - Compact 42pt row height matching iOS 26 context menu platters.
/// - Trailing SF / Cupertino symbol alignment by default.
/// - Destructive styling with red text and subtle red highlight.
/// - Selected state with leading checkmark.
/// - Haptic feedback on tap and hover glide.
/// - Keyboard focus and screen reader accessibility via [GlassFocusRegion].
class GlassContextMenuAction extends StatefulWidget {
  /// Creates a [GlassContextMenuAction].
  const GlassContextMenuAction({
    super.key,
    required this.child,
    this.onPressed,
    this.icon,
    this.iconPosition = GlassContextMenuIconPosition.leading,
    this.isDestructive = false,
    this.isSelected = false,
    this.trailing,
    this.height = 42.0,
    this.enabled = true,
  });

  /// Primary label or content widget of the action.
  final Widget child;

  /// Callback executed when this action is tapped or selected via glide.
  final VoidCallback? onPressed;

  /// Optional icon displayed with the action.
  final Widget? icon;

  /// Position of the icon relative to [child] (defaults to [GlassContextMenuIconPosition.leading]).
  final GlassContextMenuIconPosition iconPosition;

  /// Whether this action performs a destructive operation (e.g. Delete, Remove).
  final bool isDestructive;

  /// Whether this action represents an active/selected choice.
  /// When true, renders a leading checkmark icon.
  final bool isSelected;

  /// Optional trailing accessory widget (e.g. keyboard shortcut or badge).
  final Widget? trailing;

  /// Height of the action row (defaults to 42.0).
  final double height;

  /// Whether the action is interactive.
  final bool enabled;

  @override
  State<GlassContextMenuAction> createState() => _GlassContextMenuActionState();
}

class _GlassContextMenuActionState extends State<GlassContextMenuAction>
    with GlassInteractionStateMixin {
  void _handleTap(BuildContext context) {
    if (!widget.enabled) return;
    // The menu's glide release sees the same pointer up first and may have
    // already run this action and closed the menu.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    HapticFeedback.selectionClick();
    final navigator = Navigator.maybeOf(context, rootNavigator: true);
    if (navigator != null && navigator.canPop()) {
      navigator.pop();
    }
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = CupertinoTheme.of(context);
    final isDark = GlassTheme.brightnessOf(context) == Brightness.dark;
    final platter =
        context.dependOnInheritedWidgetOfExactType<_ContextActionHighlight>();

    final baseTextColor = widget.isDestructive
        ? CupertinoColors.destructiveRed
        : CupertinoColors.label.resolveFrom(context);

    final effectiveColor =
        widget.enabled ? baseTextColor : baseTextColor.withValues(alpha: 0.4);

    return GlassFocusRegion(
      enabled: widget.enabled,
      isFocusedNotifier: isFocused,
      isButton: true,
      semanticLabel: widget.child is Text ? (widget.child as Text).data : null,
      onKeyboardActivate: () => _handleTap(context),
      semanticOnTap: () => _handleTap(context),
      child: GestureDetector(
        onTap: () => _handleTap(context),
        onTapDown: (_) => isPressed.value = true,
        onTapUp: (_) => isPressed.value = false,
        onTapCancel: () => isPressed.value = false,
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        child: ListenableBuilder(
          listenable: pressedAndFocused,
          builder: (context, _) {
            final bool showHighlight = isPressed.value ||
                isFocused.value ||
                (platter?.gliding ?? false);

            final highlightColor = widget.isDestructive
                ? CupertinoColors.destructiveRed.withValues(alpha: 0.14)
                : (isDark ? CupertinoColors.white : CupertinoColors.black)
                    .withValues(alpha: 0.08);

            return AnimatedContainer(
              duration: isPressed.value
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              height: widget.height,
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              margin: EdgeInsets.symmetric(
                  horizontal: platter == null ? 0 : _kPlatterInset),
              decoration: BoxDecoration(
                color: showHighlight ? highlightColor : const Color(0x00000000),
                borderRadius: platter?.radius,
              ),
              child: Row(
                children: [
                  if (widget.isSelected) ...[
                    Icon(
                      CupertinoIcons.checkmark,
                      size: 16,
                      color: effectiveColor,
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (widget.icon != null &&
                      widget.iconPosition ==
                          GlassContextMenuIconPosition.leading) ...[
                    SizedBox(
                      width: 24,
                      child: Center(
                        child: IconTheme(
                          data: IconThemeData(color: effectiveColor, size: 20),
                          child: widget.icon!,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: DefaultTextStyle(
                      style: TextStyle(
                        color: effectiveColor,
                        fontSize: 17,
                        fontWeight: FontWeight.w400,
                        letterSpacing: -0.3,
                        fontFamily: theme.textTheme.textStyle.fontFamily,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      child: widget.child,
                    ),
                  ),
                  if (widget.trailing != null) ...[
                    const SizedBox(width: 8),
                    widget.trailing!,
                  ],
                  if (widget.icon != null &&
                      widget.iconPosition ==
                          GlassContextMenuIconPosition.trailing) ...[
                    const SizedBox(width: 12),
                    IconTheme(
                      data: IconThemeData(color: effectiveColor, size: 19),
                      child: widget.icon!,
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A liquid glass context menu following Apple iOS 26/27 and SwiftUI `.contextMenu()` design.
///
/// When long-pressed or secondary-tapped (right-clicked on desktop/web), the wrapped
/// [child] lifts above a defocused liquid glass backdrop with realistic elevation shadow,
/// while an adjacent liquid glass action platter springs open with snappy spring physics.
///
/// ## Features
/// - **Touch-and-Hold Surface Lift**: When pressed and held, the row lifts off the page
///   (about 1.036×) with a broad soft drop shadow, keeping its own corner shape.
/// - **Row-to-Preview Morph**: On commit the lifted row cross-dissolves and morphs into the
///   centred preview card in ~190ms while the page dims, and morphs back into the row on dismiss.
/// - **Haptic Surface Lift**: Fires `HapticFeedback.mediumImpact()` as the menu commits.
/// - **Native Backdrop**: A plain dimming scrim (no blur by default), matching iOS.
/// - **Elevated Specular Platter**: The action list renders in a rounded superellipse
///   liquid glass container with specular highlights.
/// - **Smart Positioning**: Automatically opens below or above the target based on available
///   screen space and clamps safely within screen edges.
/// - **Continuous Glide-to-Select**: Dragging from the long-press directly across menu items
///   highlights the hovered action with haptic ticks; releasing selects the action.
/// - **Custom Preview Support**: Supply [previewBuilder] to render custom content when lifted.
/// - **Secondary Tap Parity**: Right-click on desktop/macOS opens the menu immediately.
///
/// ## Usage
///
/// ```dart
/// GlassContextMenu(
///   actions: [
///     GlassContextMenuAction(
///       icon: const Icon(CupertinoIcons.share),
///       child: const Text('Share Contact'),
///       onPressed: () => shareContact(),
///     ),
///     GlassContextMenuAction(
///       icon: const Icon(CupertinoIcons.delete),
///       isDestructive: true,
///       child: const Text('Delete'),
///       onPressed: () => deleteContact(),
///     ),
///   ],
///   child: ContactCard(contact: contact),
/// )
/// ```
class GlassContextMenu extends StatefulWidget {
  /// Creates a [GlassContextMenu].
  const GlassContextMenu({
    super.key,
    required this.child,
    required this.actions,
    this.previewBuilder,
    this.enabled = true,
    this.enableHaptics = true,
    this.borderRadius = 32.0,
    this.previewBorderRadius,
    this.rowBorderRadius = 16.0,
    this.rowCorners,
    this.originSlotColor,
    this.backgroundColor,
    this.settings,
    this.quality,
    this.backdropBlur = 0.0,
    this.barrierColor,
    this.menuWidth = 250.0,
    this.onOpened,
    this.onDismissed,
    this.longPressDuration = const Duration(milliseconds: 700),
  });

  /// The widget that triggers the context menu.
  final Widget child;

  /// The list of actions displayed in the liquid glass action platter.
  final List<Widget> actions;

  /// Optional builder for a custom preview widget displayed when lifted.
  /// If null, [child] is displayed in the lifted preview.
  final WidgetBuilder? previewBuilder;

  /// Whether context menu interaction is enabled.
  final bool enabled;

  /// Whether to trigger haptic feedback on touch-down, lift, and action selection.
  final bool enableHaptics;

  /// Border radius of the action menu platter (defaults to 32.0, matching the
  /// continuous corners of iOS 26 context menus).
  final double borderRadius;

  /// Border radius of the preview card when opened. Defaults to 34.0 when
  /// [previewBuilder] is supplied, or [rowBorderRadius] otherwise.
  final double? previewBorderRadius;

  /// Border radius of the target row at rest and during touch-and-hold lift.
  /// Defaults to 16.0 pt matching iOS grouped section row corners.
  final double rowBorderRadius;

  /// Per-corner radii of the target row, overriding [rowBorderRadius].
  ///
  /// A row inside an inset-grouped section only rounds the corners it shares
  /// with the section card (the first row rounds its top corners, the last row
  /// its bottom corners, middle rows none). The lifted row keeps that shape
  /// exactly like a lifted `UITableViewCell`.
  final BorderRadius? rowCorners;

  /// Colour revealed in the row's slot while the row is lifted out of the page.
  ///
  /// When the row is lifted, iOS leaves an empty slot showing the page behind
  /// it. A row inside a solid section card cannot punch a hole through the
  /// card its parent paints, so supply the page colour here (for an inset
  /// grouped list that is the grouped background) and the slot is painted with
  /// it beneath the dimming scrim. Defaults to null (nothing is painted).
  final Color? originSlotColor;

  /// Optional background color of the row when lifted during touch-and-hold.
  /// Defaults to secondary system grouped background color (solid white in light mode).
  final Color? backgroundColor;

  /// Custom liquid glass shader settings for the action platter.
  final LiquidGlassSettings? settings;

  /// Glass quality tier for rendering the action platter.
  final GlassQuality? quality;

  /// Amount of gaussian blur applied to the backdrop when opened.
  final double backdropBlur;

  /// Dimming barrier color applied behind the lifted target and platter.
  final Color? barrierColor;

  /// Width of the action menu platter (defaults to 250.0).
  final double menuWidth;

  /// Optional callback invoked when the context menu is opened.
  final VoidCallback? onOpened;

  /// Optional callback invoked when the context menu is dismissed.
  final VoidCallback? onDismissed;

  /// The duration of the touch-and-hold gesture required to trigger the context menu.
  ///
  /// Defaults to 700 milliseconds, measured from touch-down on the native iOS
  /// 27 context menu (the row lifts after ~200ms and the menu commits at ~700ms).
  final Duration longPressDuration;

  @override
  State<GlassContextMenu> createState() => _GlassContextMenuState();
}

class _ContextMenuLongPressRecognizer extends LongPressGestureRecognizer {
  _ContextMenuLongPressRecognizer({
    super.debugOwner,
    super.duration,
  });

  bool _released = false;

  /// The deadline timer can run ahead of a pointer-up that is already queued
  /// behind a stalled frame (browsers in particular run timers before input).
  /// Wait one event-loop turn so a queued tap release wins over the lift.
  @override
  void didExceedDeadline() {
    Timer.run(() {
      if (_released || state != GestureRecognizerState.possible) return;
      super.didExceedDeadline();
    });
  }

  @override
  void handlePrimaryPointer(PointerEvent event) {
    if (event is PointerDownEvent) _released = false;
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _released = true;
    }
    super.handlePrimaryPointer(event);
  }
}

class _GlassContextMenuState extends State<GlassContextMenu> {
  bool _isRouteOpen = false;

  /// [pointer] is the finger that opened the menu by holding the row. It can
  /// slide on to an action and release there.
  void _openContextMenu({int? pointer, Offset? pointerOrigin}) {
    if (!widget.enabled || widget.actions.isEmpty || _isRouteOpen) return;

    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final targetRect = renderBox.localToGlobal(Offset.zero) & renderBox.size;

    setState(() {
      _isRouteOpen = true;
    });
    widget.onOpened?.call();

    if (pointer != null) {
      _keepPointerAcrossPush(pointer);
      if (widget.enableHaptics) HapticFeedback.mediumImpact();
    }

    showGlassContextMenu<void>(
      context: context,
      targetRect: targetRect,
      actions: widget.actions,
      previewBuilder: widget.previewBuilder,
      previewChild: widget.child,
      borderRadius: widget.borderRadius,
      previewBorderRadius: widget.previewBorderRadius,
      rowBorderRadius: widget.rowBorderRadius,
      rowCorners: widget.rowCorners,
      originSlotColor: widget.originSlotColor,
      backgroundColor: widget.backgroundColor,
      settings: widget.settings,
      quality: widget.quality,
      backdropBlur: widget.backdropBlur,
      barrierColor: widget.barrierColor,
      menuWidth: widget.menuWidth,
      enableHaptics: widget.enableHaptics,
      openingPointer: pointer,
      openingPointerOrigin: pointerOrigin,
    ).then((_) {
      if (mounted) {
        setState(() {
          _isRouteOpen = false;
        });
        widget.onDismissed?.call();
      }
    });
  }

  /// A [Navigator] cancels every pointer it tracks when it pushes a route, so
  /// the finger that opened the menu could never reach an action. Telling the
  /// navigator's own listener that the pointer ended leaves the pointer alive.
  void _keepPointerAcrossPush(int pointer) {
    final listener =
        Navigator.of(context, rootNavigator: true).context.findRenderObject();
    if (listener is RenderPointerListener) {
      listener.onPointerCancel?.call(PointerCancelEvent(pointer: pointer));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.actions.isEmpty) {
      return widget.child;
    }

    // The menu engages only after the full hold: anything shorter stays a tap.
    final recognizerDuration = widget.longPressDuration;

    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        _ContextMenuLongPressRecognizer: GestureRecognizerFactoryWithHandlers<
            _ContextMenuLongPressRecognizer>(
          () => _ContextMenuLongPressRecognizer(
            duration: recognizerDuration,
            debugOwner: this,
          ),
          (instance) {
            instance.onLongPressStart = (details) {
              _openContextMenu(
                pointer: instance.primaryPointer,
                pointerOrigin: details.globalPosition,
              );
            };
          },
        ),
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          () => TapGestureRecognizer(debugOwner: this),
          (instance) {
            instance.onSecondaryTapUp = (_) {
              _openContextMenu();
            };
          },
        ),
      },
      // While the menu is open the row is lifted out of the page: it is hidden
      // here and drawn by the route overlay, leaving an empty slot behind.
      child: Opacity(
        opacity: _isRouteOpen ? 0.0 : 1.0,
        child: widget.child,
      ),
    );
  }
}

/// Displays an iOS-style liquid glass context menu attached to a target rectangle.
///
/// Returns a [Future] that resolves after the context menu has closed.
Future<T?> showGlassContextMenu<T>({
  required BuildContext context,
  required Rect targetRect,
  required List<Widget> actions,
  WidgetBuilder? previewBuilder,
  Widget? previewChild,
  double borderRadius = 32.0,
  double? previewBorderRadius,
  double rowBorderRadius = 16.0,
  BorderRadius? rowCorners,
  Color? originSlotColor,
  Color? backgroundColor,
  LiquidGlassSettings? settings,
  GlassQuality? quality,
  double backdropBlur = 0.0,
  Color? barrierColor,
  double menuWidth = 250.0,
  bool enableHaptics = true,
  GlobalKey? routeStaticKey,
  bool isInteractive = false,
  Duration commitDuration = const Duration(milliseconds: 520),
  int? openingPointer,
  Offset? openingPointerOrigin,
}) async {
  assert(actions.isNotEmpty, 'Context menu actions must not be empty.');
  final navigator = Navigator.of(context, rootNavigator: true);
  final capturedThemes = CapturedModalThemes.capture(
    from: context,
    to: navigator.context,
  );
  final capturedReduceMotion =
      GlassAccessibilityData.read(context).reduceMotion;
  final rowStyle = DefaultTextStyle.of(context);
  final route = _GlassContextMenuRoute<T>(
    targetRect: targetRect,
    actions: actions,
    previewBuilder: previewBuilder,
    // The route leaves the source Material and any local text-style override.
    previewChild: previewChild == null
        ? null
        : DefaultTextStyle(
            style: rowStyle.style,
            textAlign: rowStyle.textAlign,
            softWrap: rowStyle.softWrap,
            overflow: rowStyle.overflow,
            maxLines: rowStyle.maxLines,
            textWidthBasis: rowStyle.textWidthBasis,
            textHeightBehavior: rowStyle.textHeightBehavior,
            child: previewChild,
          ),
    borderRadius: borderRadius,
    previewBorderRadius: previewBorderRadius,
    rowBorderRadius: rowBorderRadius,
    rowCorners: rowCorners,
    originSlotColor: originSlotColor,
    backgroundColor: backgroundColor,
    glassSettings: settings,
    quality: quality,
    backdropBlur: backdropBlur,
    scrimColor: barrierColor,
    menuWidth: menuWidth,
    enableHaptics: enableHaptics,
    routeStaticKey: routeStaticKey,
    isInteractive: isInteractive,
    commitDuration: commitDuration,
    openingPointer: openingPointer,
    openingPointerOrigin: openingPointerOrigin,
    capturedThemes: capturedThemes,
    capturedReduceMotion: capturedReduceMotion,
  );
  final result = await navigator.push<T>(route);
  // Keep the source row hidden until the returning overlay leaves the screen.
  await route.completed;
  return result;
}

/// Fraction of the route timeline occupied by the row "lift" before the ~450ms
/// iOS 27 spring morph into the preview & platter.
const double _kLiftSplit = 0.22;

/// Time the lift takes when the menu opens. The hold is already over, so a
/// longer lift reads as lag.
const Duration _kLiftDuration = Duration(milliseconds: 50);

/// Plays the lift in [_kLiftDuration] and the spring morph at its own pace.
class _OpenTimeline extends Curve {
  const _OpenTimeline(this.liftFraction);

  final double liftFraction;

  @override
  double transformInternal(double t) => t < liftFraction
      ? _kLiftSplit * t / liftFraction
      : _kLiftSplit +
          (1.0 - _kLiftSplit) * (t - liftFraction) / (1.0 - liftFraction);
}

/// Scale the pressed row reaches at the end of the lift (native iOS ≈ 1.04×).
const double _kLiftScale = 1.038;

/// Vertical inset above/below the action rows inside the platter.
const double _kPlatterInset = 8.0;

class _ContextActionHighlight extends InheritedWidget {
  const _ContextActionHighlight({
    required this.radius,
    required this.gliding,
    required super.child,
  });

  final BorderRadius radius;
  final bool gliding;

  @override
  bool updateShouldNotify(_ContextActionHighlight oldWidget) =>
      radius != oldWidget.radius || gliding != oldWidget.gliding;
}

/// Duration of the open spring settle window in milliseconds.
const double _kOpenSpringDurationMs = 450.0;

/// Settle window of the close springs & catch recoil in milliseconds.
const double _kCloseSpringDurationMs = 480.0;

/// Time the close springs play in. They keep their shape and run 1.5x faster.
const Duration _kCloseDuration = Duration(milliseconds: 320);

/// Native iOS 27 menu open spring (ω0 = 17.0 rad/s, ζ = 0.76).
const SpringDescription _kOpenPlatterSpring = SpringDescription(
  mass: 1.0,
  stiffness: 289.0,
  damping: 25.84,
);

/// Native iOS 27 menu close platter spring (ω0 = 18.0 rad/s, ζ = 0.86).
const SpringDescription _kClosePlatterSpring = SpringDescription(
  mass: 1.0,
  stiffness: 324.0,
  damping: 30.96,
);

/// Smooth preview-to-row return spring on dismissal (ω0 = 18.0 rad/s, ζ = 0.94).
const SpringDescription _kCloseCardReturnSpring = SpringDescription(
  mass: 1.0,
  stiffness: 324.0,
  damping: 34.0,
);

/// Coupled trigger/preview catch recoil springs (peaks ~180ms, settles ~480ms).
const SpringDescription _kCatchRecoilSpringA = SpringDescription(
  mass: 1.0,
  stiffness: 289.0,
  damping: 23.8,
);
const SpringDescription _kCatchRecoilSpringB = SpringDescription(
  mass: 1.0,
  stiffness: 324.0,
  damping: 36.0,
);

class _GlassContextMenuRoute<T> extends PopupRoute<T> {
  _GlassContextMenuRoute({
    required this.targetRect,
    required this.actions,
    this.previewBuilder,
    this.previewChild,
    required this.borderRadius,
    this.previewBorderRadius,
    this.rowBorderRadius = 16.0,
    this.rowCorners,
    this.originSlotColor,
    this.backgroundColor,
    this.glassSettings,
    this.quality,
    required this.backdropBlur,
    this.scrimColor,
    required this.menuWidth,
    required this.enableHaptics,
    this.routeStaticKey,
    this.isInteractive = false,
    this.commitDuration = const Duration(milliseconds: 520),
    this.openingPointer,
    this.openingPointerOrigin,
    this.capturedThemes = const CapturedModalThemes(),
    this.capturedReduceMotion = false,
  });

  final Rect targetRect;
  final List<Widget> actions;
  final WidgetBuilder? previewBuilder;
  final Widget? previewChild;
  final double borderRadius;
  final double? previewBorderRadius;
  final double rowBorderRadius;
  final BorderRadius? rowCorners;
  final Color? originSlotColor;
  final Color? backgroundColor;
  final LiquidGlassSettings? glassSettings;
  final GlassQuality? quality;
  final double backdropBlur;
  final CapturedModalThemes capturedThemes;
  final bool capturedReduceMotion;

  /// Optional override for the dimming scrim. When null the scrim adapts to
  /// the ambient brightness.
  final Color? scrimColor;

  // The page paints its own animated scrim; a route-level barrier colour would
  // be composited on top of it and double the dimming.
  @override
  Color? get barrierColor => null;

  final double menuWidth;
  final bool enableHaptics;
  final GlobalKey? routeStaticKey;
  final bool isInteractive;
  final Duration commitDuration;

  /// The held pointer that opened the menu, and where it was at that moment.
  final int? openingPointer;
  final Offset? openingPointerOrigin;

  // Non-interactive presentations play the lift and the iOS 27 spring morph
  // (~450ms) back to back; Reduce Motion snaps at 0ms.
  @override
  Duration get transitionDuration => capturedReduceMotion
      ? Duration.zero
      : _kLiftDuration + Duration(milliseconds: _kOpenSpringDurationMs.round());

  // The return spring morph and the parallel catch recoil.
  @override
  Duration get reverseTransitionDuration =>
      capturedReduceMotion ? Duration.zero : _kCloseDuration;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Dismiss context menu';

  Timer? _commitTimer;
  bool _isCommitted = false;
  double _dismissStartValue = 1.0;

  bool get isCommitted => _isCommitted;
  double get dismissStartValue => _dismissStartValue;

  @override
  AnimationController createAnimationController() {
    return AnimationController(
      duration: transitionDuration,
      reverseDuration: reverseTransitionDuration,
      vsync: navigator!.overlay!,
    );
  }

  @override
  TickerFuture didPush() {
    super.didPush();
    if (isInteractive) {
      final TickerFuture ticker;
      if (capturedReduceMotion) {
        controller!.value = _kLiftSplit;
        ticker = TickerFuture.complete();
      } else {
        ticker = controller!.animateTo(
          _kLiftSplit,
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
        );
      }
      if (commitDuration > Duration.zero) {
        _commitTimer = Timer(commitDuration, commitMenu);
      } else {
        commitMenu();
      }
      return ticker;
    } else {
      _isCommitted = true;
      if (capturedReduceMotion) {
        controller!.value = 1.0;
        return TickerFuture.complete();
      }
      return controller!.animateTo(
        1.0,
        duration: transitionDuration,
        curve: _OpenTimeline(
          _kLiftDuration.inMicroseconds / transitionDuration.inMicroseconds,
        ),
      );
    }
  }

  void commitMenu() {
    if (_isCommitted || !isActive || controller == null) return;
    _isCommitted = true;
    _commitTimer?.cancel();
    _commitTimer = null;
    if (enableHaptics) {
      HapticFeedback.mediumImpact();
    }
    if (capturedReduceMotion) {
      controller!.value = 1.0;
      return;
    }
    controller!.animateTo(
      1.0,
      duration: Duration(milliseconds: _kOpenSpringDurationMs.round()),
      curve: Curves.linear,
    );
  }

  void cancelInteractive() {
    if (_isCommitted) return;
    _commitTimer?.cancel();
    _commitTimer = null;
    if (isActive && navigator?.canPop() == true) {
      navigator?.pop();
    }
  }

  @override
  bool didPop(T? result) {
    _commitTimer?.cancel();
    _commitTimer = null;
    _dismissStartValue = controller?.value ?? 1.0;
    return super.didPop(result);
  }

  @override
  void dispose() {
    _commitTimer?.cancel();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    Widget page = _GlassContextMenuRouteStatic(
      key: routeStaticKey,
      route: this,
      targetRect: targetRect,
      actions: actions,
      previewBuilder: previewBuilder,
      previewChild: previewChild,
      borderRadius: borderRadius,
      previewBorderRadius: previewBorderRadius,
      rowBorderRadius: rowBorderRadius,
      rowCorners: rowCorners,
      originSlotColor: originSlotColor,
      backgroundColor: backgroundColor,
      settings: glassSettings,
      quality: quality,
      backdropBlur: backdropBlur,
      scrimColor: scrimColor,
      menuWidth: menuWidth,
      enableHaptics: enableHaptics,
      animation: animation,
    );
    return capturedThemes.wrap(page);
  }
}

class _GlassContextMenuRouteStatic extends StatefulWidget {
  const _GlassContextMenuRouteStatic({
    super.key,
    this.route,
    required this.targetRect,
    required this.actions,
    this.previewBuilder,
    this.previewChild,
    required this.borderRadius,
    this.previewBorderRadius,
    this.rowBorderRadius = 16.0,
    this.rowCorners,
    this.originSlotColor,
    this.backgroundColor,
    this.settings,
    this.quality,
    required this.backdropBlur,
    this.scrimColor,
    required this.menuWidth,
    required this.enableHaptics,
    required this.animation,
  });

  final _GlassContextMenuRoute? route;
  final Rect targetRect;
  final List<Widget> actions;
  final WidgetBuilder? previewBuilder;
  final Widget? previewChild;
  final double borderRadius;
  final double? previewBorderRadius;
  final double rowBorderRadius;
  final BorderRadius? rowCorners;
  final Color? originSlotColor;
  final Color? backgroundColor;
  final LiquidGlassSettings? settings;
  final GlassQuality? quality;
  final double backdropBlur;
  final Color? scrimColor;
  final double menuWidth;
  final bool enableHaptics;
  final Animation<double> animation;

  @override
  State<_GlassContextMenuRouteStatic> createState() =>
      _GlassContextMenuRouteStaticState();
}

class _GlassContextMenuRouteStaticState
    extends State<_GlassContextMenuRouteStatic> {
  static final SpringSimulation _kClosePlatterSim =
      SpringSimulation(_kClosePlatterSpring, 1.0, 0.20, 0.0);
  static final SpringSimulation _kCloseCardReturnSim =
      SpringSimulation(_kCloseCardReturnSpring, 0.0, 1.0, 0.0);
  static final SpringSimulation _kCatchRecoilSimA =
      SpringSimulation(_kCatchRecoilSpringA, 0.0, 1.0, 0.0);
  static final SpringSimulation _kCatchRecoilSimB =
      SpringSimulation(_kCatchRecoilSpringB, 0.0, 1.0, 0.0);
  static final SpringSimulation _kOpenPlatterSim =
      SpringSimulation(_kOpenPlatterSpring, 0.0, 1.0, 0.0);

  late final List<GlobalKey> _actionKeys;
  final GlobalKey _previewMeasureKey = GlobalKey();
  final GlobalKey _platterMeasureKey = GlobalKey();
  Size? _measuredPreviewSize;
  Size? _measuredPlatterSize;
  int? _hoveredIndex;
  int? _hoveredGroupItem;

  @override
  void initState() {
    super.initState();
    _actionKeys = List.generate(widget.actions.length, (_) => GlobalKey());
    GestureBinding.instance.pointerRouter.addGlobalRoute(_handleGlobalPointer);
    WidgetsBinding.instance.addPostFrameCallback(_measureSizes);
  }

  void _measureSizes(Duration _) {
    if (!mounted) return;
    final previewBox =
        _previewMeasureKey.currentContext?.findRenderObject() as RenderBox?;
    final platterBox =
        _platterMeasureKey.currentContext?.findRenderObject() as RenderBox?;
    bool changed = false;
    if (previewBox != null && previewBox.hasSize) {
      if (_measuredPreviewSize != previewBox.size) {
        _measuredPreviewSize = previewBox.size;
        changed = true;
      }
    }
    if (platterBox != null && platterBox.hasSize) {
      if (_measuredPlatterSize != platterBox.size) {
        _measuredPlatterSize = platterBox.size;
        changed = true;
      }
    }
    if (changed) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter
        .removeGlobalRoute(_handleGlobalPointer);
    super.dispose();
  }

  bool _openingPointerMoved = false;

  /// Whether [event] is the hold that opened the menu, still resting. Without
  /// this a release in place could run an action that opened under the finger.
  bool _isRestingHold(PointerEvent event) {
    final origin = widget.route?.openingPointerOrigin;
    if (origin == null || event.pointer != widget.route?.openingPointer) {
      return false;
    }
    _openingPointerMoved |= (event.position - origin).distance > kTouchSlop;
    return !_openingPointerMoved;
  }

  void _handleGlobalPointer(PointerEvent event) {
    if (!mounted || _isRestingHold(event)) return;
    if (event is PointerMoveEvent) {
      if (widget.route != null && !widget.route!.isCommitted) {
        final distance = (event.position - widget.targetRect.center).distance;
        if (distance > widget.targetRect.width * 0.6) {
          widget.route!.cancelInteractive();
          return;
        }
      }
      updateGlidePosition(event.position);
    } else if (event is PointerUpEvent) {
      if (widget.route != null && !widget.route!.isCommitted) {
        widget.route!.cancelInteractive();
        return;
      }
      updateGlidePosition(event.position);
      endGlide();
    } else if (event is PointerCancelEvent) {
      if (widget.route != null && !widget.route!.isCommitted) {
        widget.route!.cancelInteractive();
        return;
      }
      if (_hoveredIndex != null) {
        setState(() => _hoveredIndex = null);
      }
    }
  }

  /// Updates hovered action index when gliding with finger.
  void updateGlidePosition(Offset globalPosition) {
    int? foundIndex;
    int? foundGroupItem;

    for (int i = 0; i < _actionKeys.length; i++) {
      final key = _actionKeys[i];
      final currentContext = key.currentContext;
      if (currentContext != null) {
        final box = currentContext.findRenderObject() as RenderBox?;
        if (box != null && box.hasSize) {
          final local = box.globalToLocal(globalPosition);
          if (box.paintBounds.contains(local)) {
            final action = widget.actions[i];
            if (action is GlassContextMenuActionGroup) {
              final size =
                  Size(box.size.width - _kPlatterInset * 2, box.size.height);
              final fromLeft = local.dx - _kPlatterInset;
              if (fromLeft >= 0 && fromLeft < size.width) {
                final rtl = Directionality.of(context) == TextDirection.rtl;
                foundGroupItem = action.indexAt(
                  Offset(rtl ? size.width - fromLeft : fromLeft, local.dy),
                  size,
                );
              }
              if (foundGroupItem == null) break;
            }
            foundIndex = i;
            break;
          }
        }
      }
    }

    if (_hoveredIndex != foundIndex || _hoveredGroupItem != foundGroupItem) {
      setState(() {
        _hoveredIndex = foundIndex;
        _hoveredGroupItem = foundGroupItem;
      });
      if (foundIndex != null && widget.enableHaptics) {
        HapticFeedback.selectionClick();
      }
    }
  }

  /// Concludes glide gesture, executing the selected action if one is hovered.
  void endGlide() {
    if (ModalRoute.of(context)?.isCurrent == false) {
      _hoveredIndex = null;
      return;
    }
    if (_hoveredIndex != null && _hoveredIndex! < widget.actions.length) {
      final index = _hoveredIndex!;
      _hoveredIndex = null;
      final action = widget.actions[index];
      if (action is GlassContextMenuAction && action.enabled) {
        final navigator = Navigator.maybeOf(context, rootNavigator: true);
        if (navigator != null && navigator.canPop()) {
          navigator.pop();
        }
        action.onPressed?.call();
      } else if (action is GlassMenuItem && action.enabled) {
        final navigator = Navigator.maybeOf(context, rootNavigator: true);
        if (navigator != null && navigator.canPop()) {
          navigator.pop();
        }
        action.onTap();
      } else if (action is GlassContextMenuActionGroup) {
        final item = _hoveredGroupItem;
        if (item == null) return;
        final navigator = Navigator.maybeOf(context, rootNavigator: true);
        if (navigator != null && navigator.canPop()) {
          navigator.pop();
        }
        action.select(item);
      }
    } else {
      _hoveredIndex = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final opaque = GlassAccessibilityData.of(context).reduceTransparency;
    final vectorPlatter = GlassFrostedScope.maybeOf(context)?.overlays ?? false;
    final highlightRadius = BorderRadius.circular(
      math.max(0.0, widget.borderRadius - _kPlatterInset),
    );

    final bool isDark = GlassTheme.brightnessOf(context) == Brightness.dark;
    final GlassStyle style =
        GlassTheme.maybeOf(context)?.data.style ?? GlassStyle.ios27;
    final Color scrim = widget.scrimColor ??
        (isDark ? const Color(0x40000000) : const Color(0x32000000));

    final LiquidGlassSettings classicFallback = isDark
        ? const LiquidGlassSettings(
            glassColor: Color(0xCC252528),
            thickness: 16,
            blur: 22,
            saturation: 1.2,
            lightIntensity: 0.28,
          )
        : const LiquidGlassSettings(
            glassColor: Color(0xCCF5F5F7),
            thickness: 16,
            blur: 22,
            saturation: 1.2,
            lightIntensity: 0.35,
          );
    final effectivePlatterQuality = GlassThemeHelpers.resolveQuality(
      context,
      widgetQuality: vectorPlatter ? GlassQuality.minimal : widget.quality,
      fallback: GlassQuality.premium,
    );
    final LiquidGlassSettings platterSettings =
        GlassThemeHelpers.resolveSettings(
      context,
      explicit: widget.settings,
      fallback: classicFallback,
      isOverlayPlatter: true,
      quality: effectivePlatterQuality,
    );

    final bool hasCustomPreview = widget.previewBuilder != null;
    final Widget previewWidget = RepaintBoundary(
      child: hasCustomPreview
          ? widget.previewBuilder!(context)
          : (widget.previewChild ?? const SizedBox.shrink()),
    );

    final double effectivePreviewBorderRadius = widget.previewBorderRadius ??
        (hasCustomPreview ? 34.0 : widget.rowBorderRadius);
    final BorderRadius rowRadii =
        widget.rowCorners ?? BorderRadius.circular(widget.rowBorderRadius);
    final BorderRadius previewRadii =
        BorderRadius.circular(effectivePreviewBorderRadius);

    final bool shaderDrawsRim = !opaque &&
        style != GlassStyle.classic &&
        effectivePlatterQuality == GlassQuality.premium &&
        ImageFilter.isShaderFilterSupported;
    final Color platterBorder = shaderDrawsRim
        ? const Color(0x00000000)
        : (isDark ? const Color(0x33FFFFFF) : const Color(0x4D000000));

    Widget buildPlatter({
      bool isMeasurement = false,
      double glassProgress = 1.0,
      double contentOpacity = 1.0,
    }) {
      final double clampedGlass = glassProgress.clamp(0.0, 1.0);
      final double clampedContent = contentOpacity.clamp(0.0, 1.0);
      final outerScope = GlassMaterializeScope.maybeOf(context);
      final double effectiveGlass =
          clampedGlass * (outerScope?.glassProgress ?? 1.0);
      final double effectiveContent =
          clampedContent * (outerScope?.contentOpacity ?? 1.0);
      final Color effectivePlatterBorder =
          platterBorder.withValues(alpha: platterBorder.a * effectiveGlass);

      final content = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            side: BorderSide(color: effectivePlatterBorder, width: 0.5),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: _kPlatterInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < widget.actions.length; i++)
                KeyedSubtree(
                  key: isMeasurement ? null : _actionKeys[i],
                  child: widget.actions[i] is GlassContextMenuAction
                      ? _ContextActionHighlight(
                          radius: highlightRadius,
                          gliding: !isMeasurement && _hoveredIndex == i,
                          child: widget.actions[i],
                        )
                      : widget.actions[i] is GlassContextMenuActionGroup
                          ? _ActionGroupHover(
                              index: !isMeasurement && _hoveredIndex == i
                                  ? _hoveredGroupItem
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: _kPlatterInset),
                                child: widget.actions[i],
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: _kPlatterInset),
                              child: ClipRRect(
                                borderRadius: highlightRadius,
                                child: ColoredBox(
                                  color: !isMeasurement && _hoveredIndex == i
                                      ? (isDark
                                              ? CupertinoColors.white
                                              : CupertinoColors.black)
                                          .withValues(
                                              alpha: isDark ? 0.12 : 0.08)
                                      : const Color(0x00000000),
                                  child: widget.actions[i],
                                ),
                              ),
                            ),
                ),
            ],
          ),
        ),
      );
      // The vector surface already clips its child to this outline.
      final platterChild = vectorPlatter && !opaque
          ? content
          : ClipRSuperellipse(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              child: content,
            );

      final Widget platterCard = GlassContainer.card(
        isOverlay: true,
        useOwnLayer: !opaque,
        padding: EdgeInsets.zero,
        margin: EdgeInsets.zero,
        shape: LiquidRoundedSuperellipse(borderRadius: widget.borderRadius),
        settings: opaque ? null : platterSettings,
        quality: opaque ? null : effectivePlatterQuality,
        surfaceStyle:
            opaque ? GlassSurfaceStyle.solid : GlassSurfaceStyle.glass,
        child: platterChild,
      );

      final Widget scopedPlatter = isMeasurement
          ? platterCard
          : GlassMaterializeScope(
              glassProgress: effectiveGlass,
              contentOpacity: effectiveContent,
              contentSigma: outerScope?.contentSigma ?? 0.0,
              child: platterCard,
            );

      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          boxShadow: effectiveGlass <= 0.0
              ? null
              : [
                  BoxShadow(
                    color: CupertinoColors.black
                        .withValues(alpha: 0.08 * effectiveGlass),
                    blurRadius: 28.0,
                    offset: const Offset(0, 8.0),
                  ),
                ],
        ),
        child: scopedPlatter,
      );
    }

    final double topSafe = padding.top + 16.0;
    final double bottomSafe = screenSize.height - padding.bottom - 16.0;
    const double gap = 16.0;

    final Size effectivePreviewSize = _measuredPreviewSize ??
        (hasCustomPreview ? const Size(240.0, 201.0) : widget.targetRect.size);

    final double estimatedPlatterHeight =
        widget.actions.length * 42.0 + _kPlatterInset * 2;
    final Size effectivePlatterSize =
        _measuredPlatterSize ?? Size(widget.menuWidth, estimatedPlatterHeight);

    final double previewWidth =
        effectivePreviewSize.width.clamp(100.0, screenSize.width - 32.0);
    final double previewHeight = effectivePreviewSize.height;
    final double platterWidth =
        effectivePlatterSize.width.clamp(100.0, screenSize.width - 32.0);
    final double platterHeight = effectivePlatterSize.height;

    final double totalHeight = previewHeight + gap + platterHeight;

    final double spaceBelow = bottomSafe - widget.targetRect.bottom;
    final double spaceAbove = widget.targetRect.top - topSafe;
    bool placeBelow =
        (spaceBelow >= platterHeight + gap) || (spaceBelow >= spaceAbove);

    double restingPreviewTop;
    if (hasCustomPreview) {
      // Native iOS centres the preview on the pressed row and stacks the
      // platter beneath it, shifting the pair only as far as needed to stay
      // on screen.
      final double maxTop = bottomSafe - totalHeight;
      if (maxTop >= topSafe) {
        placeBelow = true;
        restingPreviewTop = (widget.targetRect.center.dy - previewHeight / 2.0)
            .clamp(topSafe, maxTop);
      } else if (placeBelow) {
        restingPreviewTop = topSafe;
      } else {
        final double minTop = topSafe + platterHeight + gap;
        restingPreviewTop = (widget.targetRect.bottom - previewHeight)
            .clamp(minTop, bottomSafe - previewHeight);
      }
    } else {
      restingPreviewTop = widget.targetRect.top;
    }

    final double restingPreviewLeft = hasCustomPreview
        ? ((screenSize.width - previewWidth) / 2.0)
            .clamp(16.0, screenSize.width - previewWidth - 16.0)
        : widget.targetRect.left;

    final Rect restingPreviewRect = Rect.fromLTWH(
      restingPreviewLeft,
      restingPreviewTop,
      previewWidth,
      previewHeight,
    );

    final double restingPlatterTop = placeBelow
        ? restingPreviewTop + previewHeight + gap
        : restingPreviewTop - gap - platterHeight;
    final double idealPlatterLeft =
        widget.targetRect.center.dx - (platterWidth / 2.0);
    final double restingPlatterLeft = hasCustomPreview
        ? ((screenSize.width - platterWidth) / 2.0)
            .clamp(16.0, screenSize.width - platterWidth - 16.0)
        : idealPlatterLeft.clamp(16.0, screenSize.width - platterWidth - 16.0);

    final Rect restingPlatterRect = Rect.fromLTWH(
      restingPlatterLeft,
      restingPlatterTop,
      platterWidth,
      platterHeight,
    );

    final cardColor = widget.backgroundColor ??
        (isDark ? const Color(0xFF1C1C1E) : CupertinoColors.white);

    final bool reduceMotion = (widget.route?.capturedReduceMotion ?? false) ||
        GlassAccessibilityData.of(context).reduceMotion;

    return AnimatedBuilder(
      animation: widget.animation,
      builder: (context, _) {
        final double v = widget.animation.value;
        final bool committed = widget.route?.isCommitted ?? true;
        final bool dismissing =
            committed && widget.animation.status == AnimationStatus.reverse;
        final bool interactive = widget.route?.isInteractive ?? false;

        final Rect liftedRowRect = Rect.fromCenter(
          center: widget.targetRect.center,
          width: widget.targetRect.width * _kLiftScale,
          height: widget.targetRect.height * _kLiftScale,
        );

        Rect cardRect;
        BorderRadius cardRadii;
        double shadowFactor;
        double rowAlpha;
        double previewAlpha;
        double rowScale;
        double previewScale;
        double platterGlassProgress;
        double platterContentOpacity;
        double platterScale;
        double scrimAmount;

        if (reduceMotion) {
          if (dismissing || (!committed && v == 0.0)) {
            cardRect = widget.targetRect;
            cardRadii = rowRadii;
            shadowFactor = 0.0;
            rowAlpha = 1.0;
            previewAlpha = 0.0;
            rowScale = 1.0;
            previewScale = 1.0;
            platterGlassProgress = 0.0;
            platterContentOpacity = 0.0;
            platterScale = 1.0;
            scrimAmount = 0.0;
          } else if (!committed) {
            cardRect = liftedRowRect;
            cardRadii = rowRadii;
            shadowFactor = 1.0;
            rowAlpha = 1.0;
            previewAlpha = 0.0;
            rowScale = _kLiftScale;
            previewScale = 1.0;
            platterGlassProgress = 0.0;
            platterContentOpacity = 0.0;
            platterScale = 1.0;
            scrimAmount = 0.0;
          } else {
            cardRect = restingPreviewRect;
            cardRadii = previewRadii;
            shadowFactor = 1.0;
            rowAlpha = hasCustomPreview ? 0.0 : 1.0;
            previewAlpha = hasCustomPreview ? 1.0 : 0.0;
            rowScale = hasCustomPreview ? _kLiftScale : 1.0;
            previewScale = 1.0;
            platterGlassProgress = 1.0;
            platterContentOpacity = 1.0;
            platterScale = 1.0;
            scrimAmount = 1.0;
          }
        } else if (dismissing &&
            (widget.route?.dismissStartValue ?? 1.0) >= 1.0) {
          // A partial open follows its existing geometry backwards.
          // Authentic iOS 27 spring dismissal:
          // - Platter scales 1.0 -> 0.20 (ω0 = 18.0, ζ = 0.86) into the
          //   preview/trigger center with content opacity tracking
          //   (scale - 0.20) / 0.80.
          // - Preview/trigger card eases home on a parallel spring with a
          //   subtle catch recoil peaking at ~180ms and settling cleanly.
          final double startV = widget.route?.dismissStartValue ?? 1.0;
          final double closeProgress =
              startV > 1e-4 ? ((startV - v) / startV).clamp(0.0, 1.0) : 1.0;
          final double tCloseSec =
              closeProgress * (_kCloseSpringDurationMs / 1000.0);

          final double rawCloseScale = _kClosePlatterSim.x(tCloseSec);
          platterScale = rawCloseScale.clamp(0.15, 1.05);
          final double targetContentOpacity =
              ((rawCloseScale - 0.20) / 0.80).clamp(0.0, 1.0);
          platterGlassProgress =
              ((rawCloseScale - 0.20) / 0.65).clamp(0.0, 1.0);
          platterContentOpacity = platterGlassProgress > 1e-4
              ? (targetContentOpacity / platterGlassProgress).clamp(0.0, 1.0)
              : 0.0;

          final double u = _kCloseCardReturnSim.x(tCloseSec).clamp(0.0, 1.0);
          final double recoilPulse =
              (_kCatchRecoilSimA.x(tCloseSec) - _kCatchRecoilSimB.x(tCloseSec))
                  .clamp(0.0, 0.20);
          final double recoilDy =
              (placeBelow ? -1.0 : 1.0) * 35.0 * recoilPulse;
          final double catchScale = 1.0 - 0.09 * recoilPulse;

          final Rect baseCardRect =
              Rect.lerp(restingPreviewRect, widget.targetRect, u)!;
          cardRect = Rect.fromCenter(
            center: baseCardRect.center.translate(0.0, recoilDy),
            width: baseCardRect.width * catchScale,
            height: baseCardRect.height * catchScale,
          );
          cardRadii = BorderRadius.lerp(previewRadii, rowRadii, u)!;
          shadowFactor =
              math.pow((1.0 - tCloseSec / 0.145).clamp(0.0, 1.0), 2).toDouble();
          // Fade through the card color so the enlarged preview title and
          // compact row title never draw on top of each other.
          rowAlpha =
              hasCustomPreview ? ((u - 0.24) / 0.22).clamp(0.0, 1.0) : 1.0;
          previewAlpha =
              hasCustomPreview ? (1.0 - u / 0.24).clamp(0.0, 1.0) : 0.0;
          rowScale = catchScale;
          previewScale = lerpDouble(
                1.0,
                widget.targetRect.width / previewWidth,
                u,
              )! *
              catchScale;
          scrimAmount = (1.0 - tCloseSec / 0.280).clamp(0.0, 1.0);
        } else if (v <= _kLiftSplit) {
          // Stage 1: the row lifts off the page with a broad soft shadow.
          final double raw = (v / _kLiftSplit).clamp(0.0, 1.0);
          final double p =
              interactive ? raw : Curves.easeOutCubic.transform(raw);
          final double scale = 1.0 + (_kLiftScale - 1.0) * p;
          cardRect = Rect.fromCenter(
            center: widget.targetRect.center,
            width: widget.targetRect.width * scale,
            height: widget.targetRect.height * scale,
          );
          cardRadii = rowRadii;
          shadowFactor = p;
          rowAlpha = 1.0;
          previewAlpha = 0.0;
          rowScale = scale;
          previewScale = 1.0;
          platterGlassProgress = 0.0;
          platterContentOpacity = 0.0;
          platterScale = 0.25;
          scrimAmount = 0.0;
        } else {
          // Stage 2: the lifted row morphs into the preview card while the
          // platter springs open from the preview/trigger center
          // (ω0 = 17.0 rad/s, ζ = 0.76).
          final double tNorm =
              ((v - _kLiftSplit) / (1.0 - _kLiftSplit)).clamp(0.0, 1.0);
          final double tOpenSec = tNorm * (_kOpenSpringDurationMs / 1000.0);
          final double springOpen =
              tNorm >= 1.0 ? 1.0 : _kOpenPlatterSim.x(tOpenSec);
          final double m = springOpen.clamp(0.0, 1.0);
          const fadeDuration = 0.090;
          final double rowFade = (tOpenSec / fadeDuration).clamp(0.0, 1.0);
          final double previewFade =
              (tOpenSec / fadeDuration - 1.0).clamp(0.0, 1.0);

          cardRect = Rect.lerp(liftedRowRect, restingPreviewRect, springOpen)!;
          cardRadii = BorderRadius.lerp(rowRadii, previewRadii, m)!;
          shadowFactor = 1.0;
          // Fade through the card surface so the two titles never overlap.
          rowAlpha = hasCustomPreview
              ? 1.0 - Curves.easeInOut.transform(rowFade)
              : 1.0;
          previewAlpha =
              hasCustomPreview ? Curves.easeInOut.transform(previewFade) : 0.0;
          rowScale =
              hasCustomPreview ? _kLiftScale : lerpDouble(_kLiftScale, 1.0, m)!;
          previewScale = lerpDouble(
            liftedRowRect.width / previewWidth,
            1.0,
            m,
          )!;
          platterScale = 0.25 + 0.75 * springOpen;
          platterGlassProgress = (springOpen * 2.2).clamp(0.0, 1.0);
          platterContentOpacity =
              ((platterScale - 0.25) / 0.75).clamp(0.0, 1.0);
          scrimAmount =
              Curves.easeOut.transform((tOpenSec / 0.110).clamp(0.0, 1.0));
        }

        final Widget scrimLayer = GestureDetector(
          onTap: () => Navigator.of(context, rootNavigator: true).pop(),
          behavior: HitTestBehavior.opaque,
          child: !opaque &&
                  !vectorPlatter &&
                  widget.backdropBlur > 0.0 &&
                  scrimAmount > 0.001
              ? BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: widget.backdropBlur * scrimAmount,
                    sigmaY: widget.backdropBlur * scrimAmount,
                  ),
                  child: Container(
                    color: scrim.withValues(alpha: scrim.a * scrimAmount),
                  ),
                )
              : Container(
                  color: scrim.withValues(alpha: scrim.a * scrimAmount),
                ),
        );

        final List<BoxShadow>? cardShadows = shadowFactor <= 0.0
            ? null
            : [
                BoxShadow(
                  color: CupertinoColors.black.withValues(
                    alpha: (isDark ? 0.35 : 0.20) * shadowFactor,
                  ),
                  blurRadius: 40.0 * shadowFactor,
                  offset: Offset(0, 10.0 * shadowFactor),
                ),
                BoxShadow(
                  color: CupertinoColors.black.withValues(
                    alpha: (isDark ? 0.20 : 0.06) * shadowFactor,
                  ),
                  blurRadius: 8.0 * shadowFactor,
                  offset: Offset(0, 2.0 * shadowFactor),
                ),
              ];

        return Stack(
          fit: StackFit.expand,
          children: [
            // 1. Origin slot: the page background showing where the row was
            // (native leaves the slot empty rather than white).
            if (widget.originSlotColor != null)
              Positioned.fromRect(
                rect: widget.targetRect,
                child: ColoredBox(color: widget.originSlotColor!),
              ),

            // 2. Backdrop scrim (dims the page, including the origin slot).
            Positioned.fill(child: scrimLayer),

            // 3. Hidden measurement pass (offstage) — unmounted immediately
            // once frame 1 records preview and platter dimensions so we don't
            // keep a duplicate GlassContainer.card(useOwnLayer: true) alive
            // across the entire context menu animation.
            if (_measuredPreviewSize == null || _measuredPlatterSize == null)
              Offstage(
                offstage: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KeyedSubtree(
                      key: _previewMeasureKey,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: screenSize.width - 32.0,
                        ),
                        child: previewWidget,
                      ),
                    ),
                    KeyedSubtree(
                      key: _platterMeasureKey,
                      child: SizedBox(
                        width: widget.menuWidth,
                        child: buildPlatter(isMeasurement: true),
                      ),
                    ),
                  ],
                ),
              ),

            // 4. The card surface stays opaque as its contents change.
            Positioned.fromRect(
              rect: cardRect,
              child: GestureDetector(
                onTap: () => Navigator.of(context, rootNavigator: true).pop(),
                behavior: HitTestBehavior.opaque,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: cardRadii,
                    boxShadow: cardShadows,
                  ),
                  child: ClipRSuperellipse(
                    borderRadius: cardRadii,
                    child: ColoredBox(
                      color: cardColor,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (widget.previewChild != null && rowAlpha > 0.0)
                            Opacity(
                              opacity: rowAlpha,
                              child: Transform.scale(
                                scale: rowScale,
                                child: OverflowBox(
                                  alignment: Alignment.center,
                                  minWidth: widget.targetRect.width,
                                  maxWidth: widget.targetRect.width,
                                  minHeight: widget.targetRect.height,
                                  maxHeight: widget.targetRect.height,
                                  child: widget.previewChild!,
                                ),
                              ),
                            ),
                          if (previewAlpha > 0.0)
                            Opacity(
                              opacity: previewAlpha,
                              child: Transform.scale(
                                scale: previewScale,
                                child: OverflowBox(
                                  alignment: Alignment.center,
                                  minWidth: restingPreviewRect.width,
                                  maxWidth: restingPreviewRect.width,
                                  minHeight: restingPreviewRect.height,
                                  maxHeight: restingPreviewRect.height,
                                  child: previewWidget,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 5. Action platter — scales from/into the preview/trigger center
            // and fades through GlassMaterializeScope (no ancestor Opacity
            // saveLayer over useOwnLayer glass).
            if (platterGlassProgress > 0.0)
              Positioned.fromRect(
                rect: restingPlatterRect,
                child: Transform.scale(
                  scale: platterScale,
                  alignment: Alignment.center,
                  origin: cardRect.center - restingPlatterRect.center,
                  child: buildPlatter(
                    glassProgress: platterGlassProgress,
                    contentOpacity: platterContentOpacity,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Convenience extension providing `.glassContextMenu()` on any [Widget].
extension GlassContextMenuExtension on Widget {
  /// Wraps this widget in a [GlassContextMenu] displaying [actions] on long-press or right-click.
  Widget glassContextMenu({
    Key? key,
    required List<Widget> actions,
    WidgetBuilder? previewBuilder,
    bool enabled = true,
    bool enableHaptics = true,
    double borderRadius = 32.0,
    double? previewBorderRadius,
    double rowBorderRadius = 16.0,
    BorderRadius? rowCorners,
    Color? originSlotColor,
    Color? backgroundColor,
    LiquidGlassSettings? settings,
    GlassQuality? quality,
    double backdropBlur = 0.0,
    Color? barrierColor,
    double menuWidth = 250.0,
    VoidCallback? onOpened,
    VoidCallback? onDismissed,
    Duration longPressDuration = const Duration(milliseconds: 700),
  }) {
    return GlassContextMenu(
      key: key,
      actions: actions,
      previewBuilder: previewBuilder,
      enabled: enabled,
      enableHaptics: enableHaptics,
      borderRadius: borderRadius,
      previewBorderRadius: previewBorderRadius,
      rowBorderRadius: rowBorderRadius,
      rowCorners: rowCorners,
      originSlotColor: originSlotColor,
      backgroundColor: backgroundColor,
      settings: settings,
      quality: quality,
      backdropBlur: backdropBlur,
      barrierColor: barrierColor,
      menuWidth: menuWidth,
      onOpened: onOpened,
      onDismissed: onDismissed,
      longPressDuration: longPressDuration,
      child: this,
    );
  }
}
