import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Sample enough steady frames to ignore an occasional expensive paint.
const glassGateFrames = 24;

const _sampleLimit = 5 * glassGateFrames;

const glassGateLimit = Duration(milliseconds: 20);
const _severelySlowFrames = 6;
const _severelySlowFrameLimit = Duration(milliseconds: 80);

bool glassTooSlow(List<Duration> raster) {
  if (raster.length < glassGateFrames) return false;
  final sorted = [...raster]..sort();
  return sorted[sorted.length ~/ 2] > glassGateLimit;
}

// Six consecutive severe misses can already stall the UI for half a second.
@visibleForTesting
bool glassStalled(List<Duration> raster) =>
    raster.length >= _severelySlowFrames &&
    raster.reversed.take(_severelySlowFrames).every((frame) => frame > _severelySlowFrameLimit);

/// Keeps the device tier and downgrades glass after a sustained slow stretch.
class GlassGate extends StatefulWidget {
  const GlassGate({
    super.key,
    required this.adaptive,
    required this.frosted,
    required this.onDecision,
    required this.child,
  });

  final bool adaptive;
  final bool? frosted;
  final Future<void> Function(bool) onDecision;
  final Widget child;

  @override
  State<GlassGate> createState() => _GlassGateState();
}

class _GlassGateState extends State<GlassGate> {
  final _raster = <Duration>[];
  int _framesSampled = 0;
  bool _watching = false;
  bool _skipStartupFrame = true;
  bool? _sessionDecision;
  bool? get _frosted => _sessionDecision ?? widget.frosted;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateWatch();
  }

  @override
  void didUpdateWidget(GlassGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.frosted != widget.frosted || oldWidget.adaptive != widget.adaptive) {
      _sessionDecision = null;
      _framesSampled = 0;
      _raster.clear();
      _updateWatch();
    }
  }

  void _updateWatch() {
    final reduced = GlassAccessibilityData.of(context).reduceTransparency;
    final shouldWatch =
        widget.adaptive &&
        !reduced &&
        _frosted != true &&
        (kIsWeb || defaultTargetPlatform == TargetPlatform.android);
    if (shouldWatch && !_watching) {
      _watching = true;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    } else if (!shouldWatch && _watching) {
      _stop();
      _raster.clear();
      _framesSampled = 0;
    }
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_watching) return;
    for (final timing in timings) {
      if (_skipStartupFrame) {
        _skipStartupFrame = false;
        continue;
      }
      _raster.add(timing.rasterDuration);
      final frosted = glassStalled(_raster) || glassTooSlow(_raster);
      if (!frosted && _raster.length < glassGateFrames) continue;
      _raster.clear();
      if (frosted) {
        _stop();
        setState(() => _sessionDecision = true);
        unawaited(_persist(true));
        if (kProfileMode) debugPrint('Raynotes: switched to frosted chrome');
        return;
      }
      if (_frosted == null) {
        _framesSampled += glassGateFrames;
        if (_framesSampled >= _sampleLimit) {
          _sessionDecision = false;
          unawaited(_persist(false));
        }
      }
    }
  }

  Future<void> _persist(bool frosted) async {
    try {
      await widget.onDecision(frosted);
    } catch (error) {
      debugPrint('Raynotes: couldn’t save adaptive glass preference: $error');
    }
  }

  void _stop() {
    if (!_watching) return;
    _watching = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GlassFrostedScope(
      chrome: widget.adaptive && _frosted == true,
      overlays: true,
      child: widget.child,
    );
  }
}
