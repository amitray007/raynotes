import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'note_actions.dart';
import 'search_screen.dart';

/// App-wide keys from Notes on a Mac: Command-N for a new note and Command-F
/// to search. Control works too, for Windows, Linux and Android keyboards.
/// Browsers keep some keys, such as Command-N, for themselves.
class AppShortcuts extends StatelessWidget {
  const AppShortcuts({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    void run(void Function(BuildContext) action) {
      final context = navigator.currentContext;
      if (context != null) action(context);
    }

    return CallbackShortcuts(
      bindings: {
        for (final meta in [true, false]) ...{
          SingleActivator(LogicalKeyboardKey.keyN, meta: meta, control: !meta): () =>
              run(createAndOpenNote),
          SingleActivator(LogicalKeyboardKey.keyF, meta: meta, control: !meta): () =>
              run(openSearch),
        },
      },
      // Each page's route takes focus when it opens, so key presses reach here.
      child: child,
    );
  }
}
