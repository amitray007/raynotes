import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// Keeps the iOS theme while giving desktop browser lists a draggable thumb.
class DesktopListScrollbar extends StatelessWidget {
  const DesktopListScrollbar({super.key, required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return child;
    switch (defaultTargetPlatform) {
      case TargetPlatform.linux:
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
        return RawScrollbar(
          controller: controller,
          thumbVisibility: true,
          interactive: true,
          thickness: 8,
          crossAxisMargin: 3,
          radius: const Radius.circular(4),
          thumbColor: NotesColors.of(context).label.withValues(alpha: 0.32),
          child: child,
        );
      case TargetPlatform.android:
      case TargetPlatform.fuchsia:
      case TargetPlatform.iOS:
        return child;
    }
  }
}
