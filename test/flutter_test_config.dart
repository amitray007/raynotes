import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:leak_tracker_flutter_testing/leak_tracker_flutter_testing.dart';

const _allowedLeaks = {
  // Owned by the vendored-leaks lane. Match both the type and allocation site.
  ('ValueNotifier<EndGesture?>', 'package:flutter_slidable/src/controller.dart'),
  ('_ValueNotifier<DismissGesture?>', 'package:flutter_slidable/src/controller.dart'),
  ('ValueNotifier<ResizeRequest?>', 'package:flutter_slidable/src/controller.dart'),
  ('ValueNotifier<ActionPaneType>', 'package:flutter_slidable/src/controller.dart'),
  ('ValueNotifier<bool>', 'package:appflowy_editor/src/editor_state.dart'),
  ('ValueNotifier<Map<String, dynamic>>', 'package:appflowy_editor/src/editor_state.dart'),
  (
    'ScrollController',
    'package:appflowy_editor/src/flutter/scrollable_positioned_list/src/scrollable_positioned_list.dart',
  ),
  (
    'Node',
    'package:appflowy_editor/src/editor/block_component/table_block_component/table_col.dart',
  ),
  ('Node', 'package:provider/src/listenable_provider.dart'),
  ('CurvedAnimation', 'package:liquid_glass_widgets/widgets/overlays/glass_modal_sheet.dart'),
  // The app and editor each keep these notifiers for the life of the process.
  ('ValueNotifier<ChromeBarSpec?>', 'package:raynotes/ui/widgets/chrome_bar.dart'),
  ('ValueNotifier<bool>', 'package:raynotes/ui/widgets/chrome_bar.dart'),
  (
    'KeepEditorFocusNotifier',
    'package:appflowy_editor/src/editor/editor_component/service/editor.dart',
  ),
};

final _sourceFrame = RegExp(r'\(((?:package:|file:)[^()]+?):\d+:\d+\)');
const _trackingFrames = [
  'package:flutter/',
  'package:flutter_test/',
  'package:leak_tracker',
  'package:listen/',
];

String _allocationSite(LeakReport leak) {
  final stack = leak.context?['start'].toString() ?? '';
  for (final frame in _sourceFrame.allMatches(stack)) {
    final path = frame[1]!;
    if (!_trackingFrames.any(path.startsWith)) return path;
  }
  return '(unknown allocation site)';
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // Suites opt in with LeakTesting.enable(). GC timing varies between runners.
  LeakTesting.settings = LeakTesting.settings.withCreationStackTrace();
  LeakTesting.collectedLeaksReporter = (leaks) {
    final unexpected = <String>[];
    for (final leak in leaks.notDisposed) {
      final site = _allocationSite(leak);
      if (!_allowedLeaks.contains((leak.type, site))) {
        unexpected.add('${leak.type} at $site (${leak.phase})');
      }
    }
    if (unexpected.isNotEmpty) {
      throw TestFailure('Undisposed objects:\n${unexpected.join('\n')}');
    }
  };
  await testMain();
}
