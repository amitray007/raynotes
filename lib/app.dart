import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'data/note_lock.dart';
import 'data/preferences.dart';
import 'data/store.dart';
import 'sync/sync_engine.dart';
import 'platform/android_entries.dart';
import 'theme/tokens.dart';
import 'ui/app_lock.dart';
import 'ui/folders_screen.dart';
import 'ui/glass_gate.dart';
import 'ui/widgets/chrome_bar.dart';
import 'ui/shortcuts.dart';

final _navigator = GlobalKey<NavigatorState>();

/// Gives every screen the store and the sync engine.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.store,
    required this.sync,
    required this.locker,
    required super.child,
  });

  final NotesStore store;
  final SyncEngine sync;
  final NoteLocker locker;

  static AppScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      store != oldWidget.store || sync != oldWidget.sync || locker != oldWidget.locker;
}

class RaynotesApp extends StatelessWidget {
  const RaynotesApp({
    super.key,
    required this.store,
    required this.sync,
    required this.locker,
    this.androidEntries = false,
  });

  final bool androidEntries;

  final NotesStore store;
  final SyncEngine sync;
  final NoteLocker locker;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      store: store,
      sync: sync,
      locker: locker,
      child: StreamBuilder<ThemeMode>(
        stream: store.watchThemeMode(),
        builder: (context, mode) => StreamBuilder<AccentColor>(
          stream: store.watchAccent(),
          builder: (context, accent) {
            final preset = accent.data ?? AccentPreset.yellow;
            return MaterialApp(
              title: 'Raynotes',
              debugShowCheckedModeBanner: false,
              theme: notesTheme(Brightness.light, accent: preset),
              darkTheme: notesTheme(Brightness.dark, accent: preset),
              themeMode: mode.data ?? ThemeMode.system,
              navigatorKey: _navigator,
              navigatorObservers: [chromeBar],
              builder: (context, child) => AnnotatedRegion(
                value: _systemBars(Theme.of(context).brightness),
                child: _GlassTheming(
                  store: store,
                  child: AppLockGate(
                    store: store,
                    wrapChild: androidEntries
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
              initialRoute: '/',
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                settings: const RouteSettings(name: '/', arguments: ChromeBarSpec()),
                builder: (_) => const FoldersScreen(),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Applies the glass look and Reduce Transparency preferences to every glass widget below.
class _GlassTheming extends StatelessWidget {
  const _GlassTheming({required this.store, required this.child});

  final NotesStore store;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<GlassStylePref>(
      stream: store.watchGlassStyle(),
      builder: (context, style) => StreamBuilder<bool>(
        stream: store.watchReduceTransparency(),
        builder: (context, reduce) => LiquidGlassWidgets.wrap(
          adaptiveQuality: true,
          respectSystemAccessibility: true,
          brightnessResolver: Theme.maybeBrightnessOf,
          theme: _tinted(
            style.data == GlassStylePref.classic
                ? const GlassThemeData.classic()
                : const GlassThemeData.ios27(),
            NotesColors.of(context).accent,
          ),
          child: GlassAccessibilityScope(
            reduceTransparency: reduce.data == true ? true : null,
            child: GlassGate(adaptive: style.data != GlassStylePref.classic, child: child),
          ),
        ),
      ),
    );
  }
}

/// [theme] with the accent as the primary color of every glass widget.
GlassThemeData _tinted(GlassThemeData theme, Color accent) {
  final glow = GlassGlowColors(primary: accent);
  return theme.copyWith(
    light: theme.light.copyWith(glowColors: glow),
    dark: theme.dark.copyWith(glowColors: glow),
  );
}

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
