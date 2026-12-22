import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'bench/frame_log.dart';
import 'data/blobs/binary_resolver.dart';
import 'data/note_lock.dart';
import 'data/preferences.dart';
import 'data/store.dart';
import 'l10n/delegates.dart';
import 'l10n/strings.dart';
import 'platform/android_entries.dart';
import 'sync/sync_engine.dart';
import 'theme/tokens.dart';
import 'ui/app_lock.dart';
import 'ui/folders_screen.dart';
import 'ui/glass_gate.dart';
import 'ui/widgets/chrome_bar.dart';
import 'ui/shortcuts.dart';

final _navigator = GlobalKey<NavigatorState>();

NavigatorState? get raynotesNavigator => _navigator.currentState;

/// Gives every screen the stores and the sync engine.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.store,
    required this.sync,
    required this.locker,
    this.binaries = const BinaryResolver(),
    required super.child,
  });

  final NotesStore store;
  final SyncEngine sync;
  final NoteLocker locker;
  final BinaryResolver binaries;

  static AppScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  static BinaryResolver binariesOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()?.binaries ?? const BinaryResolver();

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      store != oldWidget.store ||
      sync != oldWidget.sync ||
      locker != oldWidget.locker ||
      binaries != oldWidget.binaries;
}

class RaynotesApp extends StatefulWidget {
  const RaynotesApp({
    super.key,
    required this.store,
    required this.sync,
    required this.locker,
    this.binaries = const BinaryResolver(),
    this.androidEntries = false,
    this.initialDisplay = defaultDisplayPreferences,
    this.initialFolderOverview,
    this.initialAppLock,
    this.initialLanguageName,
  });

  /// Share targets, the Quick Note tile and widgets route into the app.
  final bool androidEntries;
  final DisplayPreferences initialDisplay;
  final FolderOverview? initialFolderOverview;
  final bool? initialAppLock;
  final String? initialLanguageName;
  final NotesStore store;
  final SyncEngine sync;
  final NoteLocker locker;
  final BinaryResolver binaries;

  @override
  State<RaynotesApp> createState() => _RaynotesAppState();
}

class _RaynotesAppState extends State<RaynotesApp> {
  late var _display = _watchDisplay();
  late var _language = _watchLanguage();

  Stream<String> _watchLanguage() {
    final store = widget.store;
    return Stream<void>.fromFuture(WidgetsBinding.instance.endOfFrame)
        .asyncExpand((_) => store.watchLanguageName());
  }

  Stream<DisplayPreferences> _watchDisplay() {
    final store = widget.store;
    final initial = widget.initialDisplay;
    return Stream<void>.fromFuture(WidgetsBinding.instance.endOfFrame).asyncExpand(
      (_) => store
          .watchDisplayPreferences()
          .skipWhile((settings) => _sameAppearance(initial, settings))
          .distinct(_sameAppearance),
    );
  }

  // GlassGate already applied the tier before saving it. A tier write alone
  // need not rebuild the MaterialApp and every route above the gate.
  static bool _sameAppearance(DisplayPreferences a, DisplayPreferences b) =>
      a.mode == b.mode &&
      a.accent.on(Brightness.light) == b.accent.on(Brightness.light) &&
      a.accent.on(Brightness.dark) == b.accent.on(Brightness.dark) &&
      a.glass == b.glass &&
      a.reduceTransparency == b.reduceTransparency;

  @override
  void didUpdateWidget(RaynotesApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.store != oldWidget.store || widget.initialDisplay != oldWidget.initialDisplay) {
      _display = _watchDisplay();
    }
    if (widget.store != oldWidget.store) _language = _watchLanguage();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return AppScope(
      store: store,
      sync: widget.sync,
      locker: widget.locker,
      binaries: widget.binaries,
      child: StreamBuilder<DisplayPreferences>(
        stream: _display,
        initialData: widget.initialDisplay,
        builder: (context, snapshot) {
          final settings = snapshot.data ?? widget.initialDisplay;
          final glass = settings.glass != GlassStylePref.classic;
          final theme = notesTheme(Brightness.light, accent: settings.accent);
          final darkTheme = notesTheme(Brightness.dark, accent: settings.accent);
          return StreamBuilder<String>(
            stream: _language,
            initialData: widget.initialLanguageName ?? settings.language.name,
            builder: (context, language) => MaterialApp(
              showPerformanceOverlay: perfOverlayEnabled,
              scrollBehavior: const NotesScrollBehavior(),
              onGenerateTitle: (context) => context.l10n.appName,
              locale: language.requireData.appLocale,
              localizationsDelegates: localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              debugShowCheckedModeBanner: false,
              theme: theme,
              darkTheme: darkTheme,
              themeMode: settings.mode,
              navigatorKey: _navigator,
              navigatorObservers: [chromeBar],
              builder: (context, child) => AnnotatedRegion(
                value: _systemBars(Theme.of(context).brightness),
                child: DefaultTextStyle(
                  // Popovers and toasts sit outside any Scaffold. Without a base
                  // style their text gets Flutter's yellow double underline.
                  style: Theme.of(context).textTheme.bodyMedium!,
                  child: LiquidGlassWidgets.wrap(
                    adaptiveQuality: true,
                    adaptiveConfig: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
                        ? const GlassAdaptiveScopeConfig(initialQuality: GlassQuality.standard)
                        : null,
                    respectSystemAccessibility: true,
                    brightnessResolver: Theme.maybeBrightnessOf,
                    theme: _tinted(
                      glass ? const GlassThemeData.ios27() : const GlassThemeData.classic(),
                      NotesColors.of(context).accent,
                      frost: glass,
                    ),
                    child: GlassAccessibilityScope(
                      reduceTransparency: settings.reduceTransparency ? true : null,
                      child: GlassGate(
                        adaptive: glass,
                        frosted: settings.adaptiveGlassFrosted,
                        onDecision: store.setAdaptiveGlassFrosted,
                        child: AppLockGate(
                          store: store,
                          initiallyEnabled: widget.initialAppLock,
                          wrapChild: widget.androidEntries
                              ? (locked, child) => AndroidEntries(
                                  locked: locked,
                                  navigator: _navigator,
                                  store: store,
                                  child: child,
                                )
                              : null,
                          child: AppShortcuts(
                            navigator: _navigator,
                            child: ChromeBarHost(navigator: _navigator, child: child!),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              initialRoute: '/',
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                settings: const RouteSettings(name: '/', arguments: ChromeBarSpec()),
                builder: (_) => FoldersScreen(initialOverview: widget.initialFolderOverview),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// [theme] with the accent as the primary color of every glass widget.
///
/// Standard quality, which Android starts at, drops the iOS 27 frost and
/// keeps a blur of a quarter of its sigma (2), so text under the bars stayed
/// readable. A blur of [_standardBlur] frosts it the way the reference does.
GlassThemeData _tinted(GlassThemeData theme, Color accent, {required bool frost}) {
  final glow = GlassGlowColors(primary: accent);
  GlassThemeVariant tint(GlassThemeVariant variant) => variant.copyWith(
    glowColors: glow,
    settings: frost
        ? variant.settings?.copyWith(blur: math.max(variant.settings?.blur ?? 0, _standardBlur))
        : null,
  );
  return theme.copyWith(light: tint(theme.light), dark: tint(theme.dark));
}

const _standardBlur = 6.0;

/// Transparent status and navigation bars with icons that contrast the page.
SystemUiOverlayStyle _systemBars(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: const Color(0x00000000),
    systemNavigationBarColor: const Color(0x00000000),
    systemNavigationBarContrastEnforced: false,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: brightness,
    systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
  );
}
