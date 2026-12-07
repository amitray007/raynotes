import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/preferences.dart';
import '../data/store.dart';
import 'driver.dart';
import 'fixture.dart';
import 'metrics.dart';
import 'platform_io.dart' if (dart.library.js_interop) 'platform_web.dart';
import 'scenarios.dart';

const benchEnabled = bool.fromEnvironment('RAYNOTES_BENCH');
const _startup = 'cold_start';
const _buildMode = kDebugMode ? 'debug' : (kProfileMode ? 'profile' : 'release');

Future<void> runBench({
  required Future<void> Function() initialize,
  required void Function(NotesStore store) launch,
}) async {
  final clock = Stopwatch()..start();
  mark('$_startup:start');
  BenchMetrics? metrics;
  try {
    await initialize();
    final store = await NotesStore.open(await openBenchDatabase());
    final seeded = await seedBench(store);
    emitBench({
      'event': 'fixture',
      'seeded': seeded,
      'notes': benchNoteCount,
      'folders': benchFolderCount,
      'mode': _buildMode,
    });

    final binding = WidgetsBinding.instance;
    final driver = BenchDriver(binding);
    metrics = BenchMetrics(binding, store.reduceTransparency)..start();
    launch(store);
    await binding.waitUntilFirstFrameRasterized.timeout(const Duration(seconds: 15));
    final firstUs = clock.elapsedMicroseconds;
    mark('$_startup:first_frame');
    final firstMemory = memoryBytes();
    final firstRebuilds = metrics.rebuildSnapshot();

    await driver.widget('populated Folders page', foldersReady, hittable: true);
    final interactiveUs = clock.elapsedMicroseconds;
    mark('$_startup:end');
    final interactiveMemory = memoryBytes();

    await metrics.drain();
    metrics.emit(
      'cold_start_first_frame',
      firstUs,
      firstFrameOnly: true,
      memory: firstMemory,
      rebuilds: firstRebuilds,
      details: {'seeded': seeded},
    );
    metrics.emit(
      'cold_start_interactive',
      interactiveUs,
      memory: interactiveMemory,
      details: {'seeded': seeded},
    );
    await BenchScenarios(driver, metrics, store).run();
    emitBench({'event': 'done', 'mode': _buildMode});
  } catch (error, stack) {
    emitBench({'event': 'error', 'message': error.toString(), 'stack': stack.toString()});
  } finally {
    metrics?.dispose();
  }
}
