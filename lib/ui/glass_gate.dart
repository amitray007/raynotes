import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Sample enough steady frames to ignore an occasional expensive paint.
const glassGateFrames = 24;

const _sampleLimit = 5 * glassGateFrames;

const glassGateLimit = Duration(milliseconds: 20);

bool glassTooSlow(List<Duration> raster) {
  if (raster.length < glassGateFrames) return false;
  final sorted = [...raster]..sort();
  return sorted[sorted.length ~/ 2] > glassGateLimit;
}

/// Selects frosted chrome once per session on slow Android and web renderers.
class GlassGate extends StatefulWidget {
  const GlassGate({super.key, required this.adaptive, required this.child});

  final bool adaptive;
  final Widget child;

  @override
  State<GlassGate> createState() => _GlassGateState();
}

class _GlassGateState extends State<GlassGate> {
  final _raster = <Duration>[];
  int _framesSampled = 0;
  bool _watching = false;
  bool _skipStartupFrame = true;
  bool? _frosted;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateWatch();
  }

  @override
  void didUpdateWidget(GlassGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.adaptive != widget.adaptive) _updateWatch();
  }

  void _updateWatch() {
    final reduced = GlassAccessibilityData.of(context).reduceTransparency;
    final shouldWatch =
        widget.adaptive &&
        !reduced &&
        _frosted == null &&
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
      if (_raster.length < glassGateFrames) continue;
      _framesSampled += _raster.length;
      final frosted = glassTooSlow(_raster);
      _raster.clear();
      if (frosted) {
        _stop();
        setState(() => _frosted = true);
        if (kProfileMode) debugPrint('Raynotes: switched to frosted chrome');
        return;
      }
      if (_framesSampled >= _sampleLimit) {
        _stop();
        _frosted = false;
        return;
      }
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
