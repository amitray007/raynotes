import 'package:flutter/material.dart';

/// iOS system colors as Notes uses them, light and dark.
@immutable
class NotesColors extends ThemeExtension<NotesColors> {
  const NotesColors({
    required this.accent,
    required this.groupedBackground,
    required this.cell,
    required this.cellPressed,
    required this.editorBackground,
    required this.label,
    required this.secondaryLabel,
    required this.tertiaryLabel,
    required this.separator,
    required this.fill,
    required this.glass,
    required this.glassBorder,
    required this.destructive,
    required this.selection,
    required this.highlight,
  });

  static const light = NotesColors(
    accent: Color(0xFFE0A800),
    groupedBackground: Color(0xFFF2F2F7),
    cell: Color(0xFFFFFFFF),
    cellPressed: Color(0xFFD1D1D6),
    editorBackground: Color(0xFFFFFFFF),
    label: Color(0xFF000000),
    secondaryLabel: Color(0x993C3C43),
    tertiaryLabel: Color(0x4D3C3C43),
    separator: Color(0x4A3C3C43),
    fill: Color(0x1F767680),
    glass: Color(0xB8FFFFFF),
    glassBorder: Color(0x33FFFFFF),
    destructive: Color(0xFFFF3B30),
    selection: Color(0x55FFCC00),
    highlight: Color(0x66FFD60A),
  );

  static const dark = NotesColors(
    accent: Color(0xFFFFD60A),
    groupedBackground: Color(0xFF000000),
    cell: Color(0xFF1C1C1E),
    cellPressed: Color(0xFF3A3A3C),
    editorBackground: Color(0xFF000000),
    label: Color(0xFFFFFFFF),
    secondaryLabel: Color(0x99EBEBF5),
    tertiaryLabel: Color(0x4DEBEBF5),
    separator: Color(0xA6545458),
    fill: Color(0x3D767680),
    glass: Color(0xB01C1C1E),
    glassBorder: Color(0x1FFFFFFF),
    destructive: Color(0xFFFF453A),
    selection: Color(0x66FFD60A),
    highlight: Color(0x66FFD60A),
  );

  Color get previewScrim => groupedBackground.computeLuminance() < 0.1
      ? const Color(0x99000000)
      : const Color(0x38000000);

  final Color accent;
  final Color groupedBackground;
  final Color cell;
  final Color cellPressed;
  final Color editorBackground;
  final Color label;
  final Color secondaryLabel;
  final Color tertiaryLabel;
  final Color separator;
  final Color fill;
  final Color glass;
  final Color glassBorder;
  final Color destructive;
  final Color selection;
  final Color highlight;

  static NotesColors of(BuildContext context) => Theme.of(context).extension<NotesColors>()!;

  /// These colors with [accent] as the tint, and a selection that follows it.
  NotesColors withAccent(Color accent) => NotesColors(
    accent: accent,
    groupedBackground: groupedBackground,
    cell: cell,
    cellPressed: cellPressed,
    editorBackground: editorBackground,
    label: label,
    secondaryLabel: secondaryLabel,
    tertiaryLabel: tertiaryLabel,
    separator: separator,
    fill: fill,
    glass: glass,
    glassBorder: glassBorder,
    destructive: destructive,
    selection: accent.withValues(alpha: selection.a),
    highlight: highlight,
  );

  @override
  NotesColors copyWith() => this;

  @override
  NotesColors lerp(NotesColors? other, double t) => t < 0.5 ? this : (other ?? this);
}

/// iOS text sizes (Dynamic Type, Large) set in Inter.
abstract final class NotesText {
  static const family = 'Inter';

  static const largeTitle = TextStyle(
    fontFamily: family,
    fontSize: 34,
    height: 41 / 34,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.37,
  );
  static const title1 = TextStyle(
    fontFamily: family,
    fontSize: 28,
    height: 34 / 28,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.36,
  );
  static const title2 = TextStyle(
    fontFamily: family,
    fontSize: 22,
    height: 28 / 22,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.35,
  );
  static const title3 = TextStyle(
    fontFamily: family,
    fontSize: 20,
    height: 25 / 20,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.38,
  );
  static const headline = TextStyle(
    fontFamily: family,
    fontSize: 17,
    height: 22 / 17,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.43,
  );
  static const body = TextStyle(
    fontFamily: family,
    fontSize: 17,
    height: 22 / 17,
    letterSpacing: -0.43,
  );
  static const subheadline = TextStyle(
    fontFamily: family,
    fontSize: 15,
    height: 20 / 15,
    letterSpacing: -0.23,
  );
  static const footnote = TextStyle(
    fontFamily: family,
    fontSize: 13,
    height: 18 / 13,
    letterSpacing: -0.08,
  );
  static const caption = TextStyle(fontFamily: family, fontSize: 12, height: 16 / 12);
}

/// Spacing and radii from the iOS inset grouped list and Liquid Glass bars.
abstract final class NotesMetrics {
  static const gutter = 16.0;
  static const groupRadius = 26.0;
  static const rowHeight = 52.0;
  static const barHeight = 48.0;
  static const barRadius = 24.0;
  static const iconButton = 44.0;
}

/// The tint choices of Appearance > Accent Color, as iOS system colors.
abstract interface class AccentColor {
  Color on(Brightness brightness);
}

class CustomAccent implements AccentColor {
  const CustomAccent(this.rgb);
  final int rgb;

  @override
  Color on(Brightness brightness) => Color(0xff000000 | rgb);
}

enum AccentPreset implements AccentColor {
  yellow('Yellow', Color(0xFFE0A800), Color(0xFFFFD60A)),
  orange('Orange', Color(0xFFFF9500), Color(0xFFFF9F0A)),
  red('Red', Color(0xFFFF3B30), Color(0xFFFF453A)),
  pink('Pink', Color(0xFFFF2D55), Color(0xFFFF375F)),
  purple('Purple', Color(0xFFAF52DE), Color(0xFFBF5AF2)),
  indigo('Indigo', Color(0xFF5856D6), Color(0xFF5E5CE6)),
  blue('Blue', Color(0xFF007AFF), Color(0xFF0A84FF)),
  green('Green', Color(0xFF34C759), Color(0xFF30D158)),
  cyan('Cyan', Color(0xFF32ADE6), Color(0xFF64D2FF)),
  teal('Teal', Color(0xFF30B0C7), Color(0xFF40C8E0));

  const AccentPreset(this.label, this.light, this.dark);

  final String label;
  final Color light;
  final Color dark;

  @override
  Color on(Brightness brightness) => brightness == Brightness.dark ? dark : light;
}

/// Scrolls with iOS physics, fling and overscroll on Android too.
///
/// [ThemeData.platform] does not reach scrolling: [ScrollBehavior] reads
/// [defaultTargetPlatform], so Android lists clamped and stretched.
class NotesScrollBehavior extends MaterialScrollBehavior {
  const NotesScrollBehavior();

  @override
  TargetPlatform getPlatform(BuildContext context) {
    final platform = super.getPlatform(context);
    return platform == TargetPlatform.android ? TargetPlatform.iOS : platform;
  }
}

ThemeData notesTheme(Brightness brightness, {AccentColor accent = AccentPreset.yellow}) {
  final palette = brightness == Brightness.dark ? NotesColors.dark : NotesColors.light;
  final colors = palette.withAccent(accent.on(brightness));
  final base = ThemeData(
    brightness: brightness,
    // Gives Cupertino page transitions, swipe-back and iOS text selection on
    // Android and web. NotesScrollBehavior covers scrolling.
    platform: TargetPlatform.iOS,
    fontFamily: NotesText.family,
    scaffoldBackgroundColor: colors.groupedBackground,
    colorScheme: ColorScheme.fromSeed(
      seedColor: colors.accent,
      brightness: brightness,
      primary: colors.accent,
      surface: colors.cell,
    ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.accent,
      selectionColor: colors.selection,
      selectionHandleColor: colors.accent,
    ),
    extensions: [colors],
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: colors.label,
      displayColor: colors.label,
      fontFamily: NotesText.family,
    ),
  );
}
