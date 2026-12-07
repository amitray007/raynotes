import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/store.dart';
import 'sync/sync_engine.dart';
import 'theme/tokens.dart';
import 'ui/folders_screen.dart';
import 'ui/shortcuts.dart';

final _navigator = GlobalKey<NavigatorState>();

/// Gives every screen the store and the sync engine.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.store, required this.sync, required super.child});

  final NotesStore store;
  final SyncEngine sync;

  static AppScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope oldWidget) => store != oldWidget.store || sync != oldWidget.sync;
}

class RaynotesApp extends StatelessWidget {
  const RaynotesApp({super.key, required this.store, required this.sync});

  final NotesStore store;
  final SyncEngine sync;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      store: store,
      sync: sync,
      child: MaterialApp(
        title: 'Raynotes',
        debugShowCheckedModeBanner: false,
        theme: notesTheme(Brightness.light),
        darkTheme: notesTheme(Brightness.dark),
        navigatorKey: _navigator,
        builder: (context, child) => AnnotatedRegion(
          value: _systemBars(Theme.of(context).brightness),
          child: AppShortcuts(navigator: _navigator, child: child!),
        ),
        home: const FoldersScreen(),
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
