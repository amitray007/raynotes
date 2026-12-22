import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/blobs/binary_resolver.dart';
import '../data/store.dart';
import 'desktop_editor_stub.dart' if (dart.library.js_interop) 'desktop_editor.dart';
import 'driver.dart';
import 'fixture.dart';
import 'metrics.dart';
import 'platform_io.dart' if (dart.library.js_interop) 'platform_web.dart';
import 'scenarios.dart';

const benchEnabled = bool.fromEnvironment('RAYNOTES_BENCH');
const benchStress = bool.fromEnvironment('RAYNOTES_BENCH_STRESS');
const benchSoak = bool.fromEnvironment('RAYNOTES_BENCH_SOAK');
const _startup = 'cold_start';
const _buildMode = kDebugMode ? 'debug' : (kProfileMode ? 'profile' : 'release');
Stopwatch? _startupClock;
final _startupPhases = <String, double>{};

/// Cumulative milliseconds from Dart entry, for tracing the first paint.
void markStartup(String phase) {
  final elapsed = _startupClock?.elapsedMicroseconds;
  if (elapsed == null) return;
  _startupPhases[phase] = elapsed / 1000;
  mark('$_startup:$phase');
}

Future<void> runBench({
  required Future<void> Function() initialize,
  required Future<void> Function(NotesStore store) launch,
  required BinaryResolver binaries,
}) async {
  final clock = _startupClock = Stopwatch()..start();
  mark('$_startup:start');
  BenchMetrics? metrics;
  try {
    await initialize();
    markStartup('binding_ready');
    final database = await openBenchDatabase();
    markStartup('database_open');
    final store = await NotesStore.open(database, binaries: binaries);
    markStartup('store_ready');
    final seeded = await seedBench(store);
    markStartup('fixture_ready');
    emitBench({
      'event': 'fixture',
      'seeded': seeded,
      'notes': benchNoteCount,
      'folders': benchFolderCount,
      'mode': _buildMode,
    });

    final binding = WidgetsBinding.instance;
    final driver = BenchDriver(binding);
    metrics = BenchMetrics(binding, store)..start();
    await launch(store);
    Timer? retryFrame;
    if (kIsWeb) {
      // CanvasKit reports buffered timings when another frame finishes.
      // Request another frame while an idle startup waits for its first batch.
      await binding.endOfFrame;
      retryFrame = Timer.periodic(const Duration(milliseconds: 150), (_) {
        if (!binding.firstFrameRasterized) binding.scheduleFrame();
      });
    }
    try {
      await binding.waitUntilFirstFrameRasterized.timeout(const Duration(seconds: 15));
    } finally {
      retryFrame?.cancel();
    }
    final firstUs = clock.elapsedMicroseconds;
    mark('$_startup:first_frame');
    final firstMemory = memoryBytes();
    final firstRebuilds = metrics.rebuildSnapshot();

    if (kIsWeb && desktopEditorBench) {
      await runDesktopEditorBench(driver, store);
      return;
    }
    await driver.widget('populated Folders page', foldersReady, hittable: true);
    final interactiveUs = clock.elapsedMicroseconds;
    mark('$_startup:end');
    _startupClock = null;
    final interactiveMemory = memoryBytes();

    await metrics.drain();
    metrics.emit(
      'cold_start_first_frame',
      firstUs,
      firstFrameOnly: true,
      memory: firstMemory,
      rebuilds: firstRebuilds,
      details: {'seeded': seeded, 'startupPhasesMs': _startupPhases},
    );
    metrics.emit(
      'cold_start_interactive',
      interactiveUs,
      memory: interactiveMemory,
      details: {'seeded': seeded},
    );
    final scenarios = BenchScenarios(driver, metrics, store);
    await (benchSoak
        ? scenarios.runSoak()
        : benchStress
        ? scenarios.runStress()
        : scenarios.run());
    emitBench({'event': 'done', 'mode': _buildMode});
  } catch (error, stack) {
    emitBench({'event': 'error', 'message': error.toString(), 'stack': stack.toString()});
  } finally {
    _startupClock = null;
    metrics?.dispose();
  }
}
