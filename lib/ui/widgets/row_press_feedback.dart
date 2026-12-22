import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// How long a finger rests on a note or folder before its menu opens.
const rowHoldDuration = Duration(milliseconds: 350);

/// Paints touch feedback independently of the tap and long-press arena.
class RowPressFeedback extends StatefulWidget {
  const RowPressFeedback({
    super.key,
    required this.onTap,
    required this.builder,
    required this.child,
  });

  final VoidCallback? onTap;
  final ValueWidgetBuilder<bool> builder;
  final Widget child;

  @override
  State<RowPressFeedback> createState() => _RowPressFeedbackState();
}

class _RowPressFeedbackState extends State<RowPressFeedback> {
  static const _releaseDelay = Duration(milliseconds: 50);
  int? _pointer;
  Offset _origin = Offset.zero;
  bool _pressed = false;
  Timer? _release;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null || event.buttons != kPrimaryButton) return;
    _release?.cancel();
    _pointer = event.pointer;
    _origin = event.position;
    _setPressed(true);
  }

  void _move(PointerMoveEvent event) {
    if (!mounted || event.pointer != _pointer) return;
    final slop = computeHitSlop(event.kind, MediaQuery.maybeGestureSettingsOf(context));
    if ((event.position - _origin).distance > slop) _cancel(event);
  }

  void _cancel(PointerEvent event) {
    if (!mounted || event.pointer != _pointer) return;
    _pointer = null;
    _setPressed(false);
  }

  void _up(PointerUpEvent event) {
    // A held row can leave the list, for example on sync, before the finger lifts.
    if (!mounted || event.pointer != _pointer) return;
    _pointer = null;
    // Give even a down/up pair delivered in one frame a visible highlight.
    _release = Timer(_releaseDelay, () => _setPressed(false));
  }

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: widget.onTap,
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: widget.onTap == null ? null : _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _cancel,
      child: widget.builder(context, widget.onTap != null && _pressed, widget.child),
    ),
  );
}
