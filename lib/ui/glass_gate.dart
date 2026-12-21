import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Sample enough steady frames to ignore an occasional expensive paint.
const glassGateFrames = 24;

const _sampleLimit = 5 * glassGateFrames;
const _recoverySampleLimit = 5 * _sampleLimit;

/// The median raster limit on a 60 Hz screen, 1.2 frame budgets.
const glassGateLimit = Duration(milliseconds: 20);
const _severelySlowFrames = 6;
const _severelySlowFrameLimit = Duration(milliseconds: 80);

/// Scales [glassGateLimit] to the frame budget of a faster screen.
Duration glassGateLimitFor(double refreshRate) {
  if (refreshRate <= 60) return glassGateLimit;
  return Duration(microseconds: (1.2 * Duration.microsecondsPerSecond / refreshRate).round());
}

// Live glass gets one retry when frosted frames leave this much headroom.
Duration _recoveryLimitFor(Duration gateLimit) => gateLimit * 0.6;

bool glassTooSlow(List<Duration> raster, {Duration limit = glassGateLimit}) {
  if (raster.length < glassGateFrames) return false;
  final sorted = [...raster]..sort();
  return sorted[sorted.length ~/ 2] > limit;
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
  int _goodFrostedFrames = 0;
  bool _recoveryUsed = false;
  bool _probing = false;
  bool _watching = false;
  bool _skipStartupFrame = true;
  bool? _sessionDecision;
  // A saved "frosted" no longer carries over: each launch tries live glass
  // again, so one slow stretch can't keep a phone flat for good.
  bool? get _frosted =>
      _probing ? false : _sessionDecision ?? (widget.frosted == false ? false : null);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateWatch();
  }

  @override
  void didUpdateWidget(GlassGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.adaptive != widget.adaptive) {
      _sessionDecision = null;
      _probing = false;
      _recoveryUsed = false;
      _resetSamples();
    }
    _updateWatch();
  }

  void _updateWatch() {
    final reduced = GlassAccessibilityData.of(context).reduceTransparency;
    final shouldWatch =
        widget.adaptive &&
        !reduced &&
        (_frosted != true || !_recoveryUsed) &&
        (kIsWeb || defaultTargetPlatform == TargetPlatform.android);
    if (shouldWatch && !_watching) {
      _watching = true;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    } else if (!shouldWatch && _watching) {
      _stop();
      _resetSamples();
    }
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_watching) return;
    final limit = glassGateLimitFor(
      SchedulerBinding.instance.platformDispatcher.implicitView?.display.refreshRate ?? 60,
    );
    for (final timing in timings) {
      if (_skipStartupFrame) {
        _skipStartupFrame = false;
        continue;
      }
      final duration = timing.rasterDuration;
      if (_frosted == true) {
        if (_sampleRecovery(duration, _recoveryLimitFor(limit))) return;
        continue;
      }
      _raster.add(duration);
      final frosted = glassStalled(_raster) || glassTooSlow(_raster, limit: limit);
      if (!frosted && _raster.length < glassGateFrames) continue;
      _raster.clear();
      if (frosted) {
        _stop();
        _recoveryUsed = true;
        setState(() {
          _probing = false;
          _sessionDecision = true;
        });
        if (kProfileMode) debugPrint('Raynotes: switched to frosted chrome');
        return;
      }
      if (_frosted == null || _probing) {
        _framesSampled += glassGateFrames;
        if (_framesSampled >= _sampleLimit) {
          // Keep the saved fallback through an interrupted trial.
          if (_probing) {
            setState(() {
              _probing = false;
              _sessionDecision = false;
            });
          } else {
            _sessionDecision = false;
          }
          unawaited(_persist(false));
        }
      }
    }
  }

  // Test live glass once per launch after a run of fast frosted frames.
  // These are existing frames, so an idle page never schedules probe traffic.
  bool _sampleRecovery(Duration raster, Duration recoveryLimit) {
    _framesSampled++;
    _goodFrostedFrames = raster <= recoveryLimit ? _goodFrostedFrames + 1 : 0;
    if (_goodFrostedFrames >= _sampleLimit) {
      _recoveryUsed = true;
      _resetSamples();
      setState(() => _probing = true);
      return true;
    }
    if (_framesSampled >= _recoverySampleLimit) {
      _recoveryUsed = true;
      _stop();
      return true;
    }
    return false;
  }

  void _resetSamples() {
    _framesSampled = 0;
    _goodFrostedFrames = 0;
    _raster.clear();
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
    // CanvasKit redraws each backdrop filter while content moves beneath it.
    final frosted = widget.adaptive && (kIsWeb || _frosted == true);
    return GlassFrostedScope(
      chrome: frosted,
      // Menus and dialogs sample the page like the chrome does; they fall
      // back to the frosted platter only with frosted chrome or Classic.
      overlays: frosted || !widget.adaptive,
      child: widget.child,
    );
  }
}
