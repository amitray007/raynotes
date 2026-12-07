import 'package:flutter/material.dart';

import 'data/store.dart';
import 'sync/sync_engine.dart';
import 'theme/tokens.dart';
import 'ui/folders_screen.dart';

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
        home: const FoldersScreen(),
      ),
    );
  }
}
