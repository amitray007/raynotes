import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/preferences.dart';
import '../data/store.dart';
import 'platform_io.dart' if (dart.library.js_interop) 'platform_web.dart';

void emitBench(Map<String, Object?> data) =>
    debugPrintSynchronously('RAYNOTES_BENCH ${jsonEncode(data)}');

class BenchMetrics {
  BenchMetrics(this.binding, this.store) : _previousRebuildHook = debugOnRebuildDirtyWidget {
    binding.addTimingsCallback(_recordTimings);
    if (kDebugMode) debugOnRebuildDirtyWidget = _recordRebuild;
  }

  final WidgetsBinding binding;
  final NotesStore store;
  final RebuildDirtyWidgetCallback? _previousRebuildHook;
  final _frames = <FrameTiming>[];
  final _rebuilds = <String, int>{};
  late final _builtElements = Expando<bool>();
  bool _countRebuilds = false;
  late int _startUs;
  late int _endUs;

  void _recordTimings(List<FrameTiming> batch) => _frames.addAll(batch);

  void _recordRebuild(Element element, bool builtOnce) {
    _previousRebuildHook?.call(element, builtOnce);
    // Flutter only updates builtOnce when console rebuild logging is enabled.
    final rebuilt = builtOnce || _builtElements[element] == true;
    _builtElements[element] = true;
    if (_countRebuilds && rebuilt) {
      final type = element.widget.runtimeType.toString();
      _rebuilds.update(type, (count) => count + 1, ifAbsent: () => 1);
    }
  }

  void start() {
    _startUs = frameClockMicros();
    _frames.clear();
    _rebuilds.clear();
    _countRebuilds = kDebugMode;
  }

  Map<String, int> rebuildSnapshot() => Map.of(_rebuilds);

  Future<void> drain() async {
    _countRebuilds = false;
    _endUs = frameClockMicros();
    if (kIsWeb) {
      // Web submits a pending batch only when another frame rasterizes.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await binding.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    } else {
      await _drainNativeTimings();
    }
  }

  Future<void> _drainNativeTimings() async {
    await binding.endOfFrame;
    // Wait for a frame built after the window, so earlier slow rasters make the batch.
    final fenceUs = frameClockMicros();
    await binding.endOfFrame;
    final wait = Stopwatch()..start();
    while (!_frames.any(
      (frame) => frame.timestampInMicroseconds(FramePhase.buildStart) >= fenceUs,
    )) {
      if (wait.elapsed > const Duration(seconds: 15)) {
        throw StateError('Timed out waiting for the Android raster thread');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  void emit(
    String scenario,
    int elapsedUs, {
    bool firstFrameOnly = false,
    Map<String, int>? memory,
    Map<String, int>? rebuilds,
    Map<String, Object?> details = const {},
  }) {
    final inWindow = _frames.where((frame) {
      final start = frame.timestampInMicroseconds(FramePhase.buildStart);
      return start >= _startUs && start <= _endUs;
    });
    final frames = firstFrameOnly ? inWindow.take(1) : inWindow;
    final totals = frames.map((frame) => frame.totalSpan.inMicroseconds).toList();
    final top = (rebuilds ?? _rebuilds).entries.toList()
      ..sort((a, b) {
        final count = b.value.compareTo(a.value);
        return count == 0 ? a.key.compareTo(b.key) : count;
      });
    emitBench({
      'event': 'scenario',
      'scenario': scenario,
      'elapsedMs': elapsedUs / 1000,
      'frameCount': totals.length,
      'buildMs': _distribution(frames.map((frame) => frame.buildDuration.inMicroseconds)),
      'rasterMs': _distribution(frames.map((frame) => frame.rasterDuration.inMicroseconds)),
      'totalMs': _distribution(totals),
      'over16_7Pct': _overBudget(totals, 16700),
      'over33Pct': _overBudget(totals, 33000),
      'memoryBytes': memory ?? memoryBytes(),
      if (kDebugMode) 'topRebuilds': {for (final entry in top.take(20)) entry.key: entry.value},
      ...details,
    });
  }

  Future<void> measure(String name, Future<void> Function() action) async {
    start();
    mark('$name:start');
    final trace = TimelineTask()..start('Raynotes benchmark: $name');
    final clock = Stopwatch()..start();
    try {
      await action();
    } finally {
      clock.stop();
      trace.finish();
      mark('$name:end');
    }
    final memory = memoryBytes();
    await drain();
    emit(
      name,
      clock.elapsedMicroseconds,
      memory: memory,
      details: {
        'reduceTransparency': await store.reduceTransparency(),
        'adaptiveGlassFrosted': await store.adaptiveGlassFrosted(),
      },
    );
    _frames.clear();
  }

  void dispose() {
    binding.removeTimingsCallback(_recordTimings);
    if (kDebugMode) debugOnRebuildDirtyWidget = _previousRebuildHook;
  }
}

Map<String, double>? _distribution(Iterable<int> values) {
  final sorted = values.toList()..sort();
  if (sorted.isEmpty) return null;
  double at(double p) => sorted[(sorted.length * p).ceil() - 1] / 1000;
  return {'p50': at(0.50), 'p90': at(0.90), 'p99': at(0.99), 'max': sorted.last / 1000};
}

double? _overBudget(List<int> values, int threshold) =>
    values.isEmpty ? null : 100 * values.where((us) => us > threshold).length / values.length;
