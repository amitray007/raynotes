import 'package:flutter/widgets.dart';
import '../../src/engine/liquid_glass_render_scope.dart';
import '../../src/renderer/liquid_glass_renderer.dart';
import '../../liquid_glass_setup.dart';
import '../../types/glass_quality.dart';

/// A custom inherited widget that provides [LiquidGlassSettings] to descendants.
///
/// This is used by [AdaptiveLiquidGlassLayer] to ensure that settings are
/// passed down to children even when the underlying renderer is using a
/// fallback implementation (like `LightweightLiquidGlass` on Skia/Web) that
/// might not have its own inherited widget provider exposed.
class InheritedLiquidGlass extends InheritedWidget {
  /// Creates an inherited widget that holds [LiquidGlassSettings].
  const InheritedLiquidGlass({
    required this.settings,
    this.quality = GlassQuality.standard,
    this.isBlurProvidedByAncestor = false,
    this.avoidsRefraction = false,
    this.hasExplicitSettings = true,
    this.hasExplicitQuality = true,
    required super.child,
    super.key,
  });

  /// The glass settings to share with the subtree.
  final LiquidGlassSettings settings;

  /// The rendering quality to share with the subtree.
  final GlassQuality quality;

  /// Whether a parent layer is already providing the backdrop blur.
  /// Used for performance optimization to avoid redundant BackdropFilters.
  final bool isBlurProvidedByAncestor;

  /// Whether children should avoid high-fidelity refraction.
  /// Set to true by containers like GlassContainer.card to prevent refraction artifacts
  /// when glass is nested within glass.
  final bool avoidsRefraction;

  /// Whether [settings] was explicitly supplied to the ancestor layer rather
  /// than synthesized from the ambient [GlassTheme].
  final bool hasExplicitSettings;

  /// Whether [quality] was explicitly supplied to the ancestor layer rather
  /// than synthesized from the ambient [GlassTheme] fallback.
  final bool hasExplicitQuality;

  /// Reads the nearest wrapper. Use [listen] for render-time dependencies.
  static InheritedLiquidGlass? maybeOf(BuildContext context, {bool listen = true}) =>
      listen
          ? context.dependOnInheritedWidgetOfExactType<InheritedLiquidGlass>()
          : context.getInheritedWidgetOfExactType<InheritedLiquidGlass>();

  /// Reads the settings from the nearest native renderer layer, if present.
  static LiquidGlassSettings? rendererSettingsOf(BuildContext context, {bool listen = true}) =>
      (listen
          ? context.dependOnInheritedWidgetOfExactType<LiquidGlassRenderScope>()
          : context.getInheritedWidgetOfExactType<LiquidGlassRenderScope>())?.settings;

  /// Whether the nearest adaptive or renderer layer supplies explicit settings.
  static bool hasExplicitSettingsOf(BuildContext context) =>
      maybeOf(context)?.hasExplicitSettings ?? (rendererSettingsOf(context) != null);

  /// Whether the nearest adaptive layer supplies an explicit quality.
  static bool hasExplicitQualityOf(BuildContext context) =>
      maybeOf(context)?.hasExplicitQuality ?? false;

  /// Reads adaptive settings or falls back to the native renderer scope.
  /// Pass `listen: false` for a one-shot read, such as an event or an assertion.
  static LiquidGlassSettings? of(BuildContext context, {bool listen = true}) =>
      maybeOf(context, listen: listen)?.settings ??
      rendererSettingsOf(context, listen: listen);

  /// Reads layer settings, then global settings, then the default settings.
  static LiquidGlassSettings ofOrDefault(BuildContext context) =>
      of(context) ??
      LiquidGlassWidgets.globalSettings ??
      const LiquidGlassSettings();

  @override
  bool updateShouldNotify(InheritedLiquidGlass oldWidget) {
    return settings != oldWidget.settings ||
        quality != oldWidget.quality ||
        isBlurProvidedByAncestor != oldWidget.isBlurProvidedByAncestor ||
        avoidsRefraction != oldWidget.avoidsRefraction ||
        hasExplicitSettings != oldWidget.hasExplicitSettings ||
        hasExplicitQuality != oldWidget.hasExplicitQuality;
  }
}
