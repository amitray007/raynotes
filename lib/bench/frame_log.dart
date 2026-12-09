import 'dart:async';
import 'dart:convert';
import 'dart:ui' show FrameTiming;

import 'package:flutter/widgets.dart';

/// Device sessions: `--profile --dart-define=RAYNOTES_FRAMELOG=true`.
const frameLogEnabled = bool.fromEnvironment('RAYNOTES_FRAMELOG');

/// Draws Flutter's frame-time graphs over the app, for checking stutter on a
/// phone without a cable: `--dart-define=RAYNOTES_PERF_OVERLAY=true`.
const perfOverlayEnabled = bool.fromEnvironment('RAYNOTES_PERF_OVERLAY');

/// Prints one `RAYNOTES_FRAMES` line every 2 seconds that had frames.
void startFrameLog() {
  final binding = WidgetsBinding.instance;
  final batch = <FrameTiming>[];
  binding.addTimingsCallback(batch.addAll);
  Timer.periodic(const Duration(seconds: 2), (_) {
    if (batch.isEmpty) return;
    final frames = List.of(batch);
    batch.clear();
    int ms(Duration d) => d.inMicroseconds ~/ 1000;
    List<int> sorted(Iterable<int> values) => values.toList()..sort();
    int pct(List<int> s, double p) => s[((s.length - 1) * p).round()];
    final build = sorted(frames.map((f) => ms(f.buildDuration)));
    final raster = sorted(frames.map((f) => ms(f.rasterDuration)));
    final total = sorted(frames.map((f) => ms(f.totalSpan)));
    debugPrint(
      'RAYNOTES_FRAMES ${jsonEncode({'t': DateTime.now().toIso8601String().substring(11, 19), 'dark': binding.platformDispatcher.platformBrightness.name == 'dark', 'n': frames.length, 'build50': pct(build, .5), 'build90': pct(build, .9), 'buildMax': build.last, 'raster50': pct(raster, .5), 'raster90': pct(raster, .9), 'rasterMax': raster.last, 'over16': total.where((t) => t > 16).length, 'over33': total.where((t) => t > 33).length})}',
    );
  });
}
