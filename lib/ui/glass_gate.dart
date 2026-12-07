import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../data/preferences.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'widgets/glass.dart';

/// How many frames the slow-device check watches.
const glassGateFrames = 120;

/// The median raster time above which glass is too heavy for the device.
const glassGateLimit = Duration(milliseconds: 20);

/// Whether [raster] shows a device too slow for glass: at least
/// [glassGateFrames] frames and a median raster time over [glassGateLimit].
bool glassTooSlow(List<Duration> raster) {
  if (raster.length < glassGateFrames) return false;
  final sorted = [...raster]..sort();
  return sorted[sorted.length ~/ 2] > glassGateLimit;
}

/// On Android, watches the first frames with glass on. When the median raster
/// time is too high it turns Reduce Transparency on once and tells the user.
class GlassGate extends StatefulWidget {
  const GlassGate({super.key, required this.store, required this.child});

  final NotesStore store;
  final Widget child;

  @override
  State<GlassGate> createState() => _GlassGateState();
}

class _GlassGateState extends State<GlassGate> {
  final _raster = <Duration>[];
  bool _watching = false;
  bool _notice = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) unawaited(_start());
  }

  Future<void> _start() async {
    final store = widget.store;
    if (await store.glassGateRan() || await store.reduceTransparency()) return;
    if (!mounted) return;
    _watching = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_watching) return;
    _raster.addAll(timings.map((t) => t.rasterDuration));
    if (_raster.length < glassGateFrames) return;
    _stop();
    unawaited(_decide());
  }

  Future<void> _decide() async {
    final store = widget.store;
    await store.setGlassGateRan();
    if (!glassTooSlow(_raster) || await store.reduceTransparency()) return;
    await store.setReduceTransparency(true);
    if (!mounted) return;
    setState(() => _notice = true);
    _hide = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _notice = false);
    });
  }

  void _stop() {
    if (!_watching) return;
    _watching = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  @override
  void dispose() {
    _stop();
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_notice) return widget.child;
    final colors = NotesColors.of(context);
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        Positioned(
          left: NotesMetrics.gutter,
          right: NotesMetrics.gutter,
          top: MediaQuery.paddingOf(context).top + 8,
          child: Material(
            type: MaterialType.transparency,
            child: GlassSurface(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Glass effects were turned off to keep Raynotes smooth. '
                'You can turn them back on in Settings.',
                style: NotesText.subheadline.copyWith(color: colors.label),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
