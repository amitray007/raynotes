import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

typedef WidgetMatch = bool Function(Widget widget);

class BenchDriver {
  BenchDriver(this.binding);

  final WidgetsBinding binding;
  final _pointerClock = Stopwatch()..start();
  int _pointer = 0;

  Size get viewport {
    final view = binding.platformDispatcher.implicitView!;
    return view.physicalSize / view.devicePixelRatio;
  }

  Element? find(WidgetMatch matches, {bool hittable = false, Element? below}) {
    Element? found;
    void visit(Element element) {
      if (found != null || !element.mounted) return;
      final widget = element.widget;
      if (widget is Offstage && widget.offstage) return;
      if (matches(widget) && (!hittable || _canHit(element))) {
        found = element;
      } else {
        element.visitChildElements(visit);
      }
    }

    final root = below ?? binding.rootElement;
    if (root != null) visit(root);
    return found;
  }

  Future<void> until(String label, bool Function() condition) async {
    final clock = Stopwatch()..start();
    while (!condition()) {
      if (clock.elapsed > const Duration(seconds: 10)) {
        throw StateError('Timed out waiting for $label');
      }
      await pause(24);
    }
  }

  Future<Element> widget(
    String label,
    WidgetMatch matches, {
    bool hittable = false,
    Element? below,
  }) async {
    Element? result;
    await until(label, () => (result = find(matches, hittable: hittable, below: below)) != null);
    return result!;
  }

  Future<void> tap(
    String label,
    WidgetMatch matches, {
    Duration hold = const Duration(milliseconds: 35),
  }) async {
    final target = await widget(label, matches, hittable: true);
    await tapAt(_center(target.renderObject! as RenderBox), hold: hold);
  }

  Future<void> tapAt(Offset at, {Duration hold = const Duration(milliseconds: 35)}) async {
    _down(at);
    await Future<void>.delayed(hold);
    _up(at);
  }

  Future<void> flingUp(ScrollPosition position) async {
    final delta = -viewport.height * 0.43 / 6;
    var at = Offset(viewport.width * 0.49, viewport.height * 0.74);
    final drag = position.drag(DragStartDetails(globalPosition: at), () {});
    for (var i = 0; i < 6; i++) {
      await pause(13);
      at += Offset(0, delta);
      drag.update(
        DragUpdateDetails(globalPosition: at, delta: Offset(0, delta), primaryDelta: delta),
      );
    }
    drag.end(
      DragEndDetails(
        velocity: const Velocity(pixelsPerSecond: Offset(0, -2300)),
        primaryVelocity: -2300,
      ),
    );
  }

  /// Drags horizontally across the center of [target] by [dx] in six steps.
  Future<void> swipe(Element target, double dx) async {
    var at = _center(target.renderObject! as RenderBox);
    _down(at);
    for (var i = 0; i < 6; i++) {
      await pause(16);
      at += Offset(dx / 6, 0);
      binding.handlePointerEvent(
        PointerMoveEvent(
          pointer: _pointer,
          position: at,
          delta: Offset(dx / 6, 0),
          timeStamp: _timestamp,
        ),
      );
    }
    _up(at);
  }

  Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  Duration get _timestamp => _pointerClock.elapsed;

  void _down(Offset at) {
    binding.handlePointerEvent(
      PointerDownEvent(pointer: ++_pointer, position: at, timeStamp: _timestamp),
    );
  }

  void _up(Offset at) {
    binding.handlePointerEvent(
      PointerUpEvent(pointer: _pointer, position: at, timeStamp: _timestamp),
    );
  }

  Offset _center(RenderBox box) => box.localToGlobal(box.size.center(Offset.zero));

  bool _canHit(Element element) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final at = _center(box);
    if (!(Offset.zero & viewport).contains(at)) return false;
    final result = HitTestResult();
    binding.hitTestInView(result, at, binding.platformDispatcher.implicitView!.viewId);
    return result.path.any((entry) => identical(entry.target, box));
  }
}
