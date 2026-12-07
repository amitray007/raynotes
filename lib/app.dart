import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'data/note_lock.dart';
import 'data/preferences.dart';
import 'data/store.dart';
import 'sync/sync_engine.dart';
import 'theme/tokens.dart';
import 'ui/folders_screen.dart';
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
  const RaynotesApp({super.key, required this.store, required this.sync, required this.locker});

  final NotesStore store;
  final SyncEngine sync;
  final NoteLocker locker;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      store: store,
      sync: sync,
      locker: locker,
      child: MaterialApp(
        title: 'Raynotes',
        debugShowCheckedModeBanner: false,
        theme: notesTheme(Brightness.light),
        darkTheme: notesTheme(Brightness.dark),
        navigatorKey: _navigator,
        builder: (context, child) => AnnotatedRegion(
          value: _systemBars(Theme.of(context).brightness),
          child: _GlassTheming(
            store: store,
            child: AppShortcuts(navigator: _navigator, child: child!),
          ),
        ),
        home: const FoldersScreen(),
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
          theme: style.data == GlassStylePref.classic
              ? const GlassThemeData.classic()
              : const GlassThemeData.ios27(),
          child: GlassAccessibilityScope(
            reduceTransparency: reduce.data == true ? true : null,
            child: child,
          ),
        ),
      ),
    );
  }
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
