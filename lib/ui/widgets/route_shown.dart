import 'dart:async';

import 'package:flutter/widgets.dart';

/// Lets a screen stop listening to the store while another page covers it.
///
/// Each note save makes every open list query all notes again. Screens under
/// the editor are not on screen, so with this mixin they stop listening when a
/// page fully covers them and listen again, for one fresh read, as that page
/// starts to leave.
mixin RouteShownState<T extends StatefulWidget> on State<T> {
  /// False while a page route fully covers this one.
  final routeShown = ValueNotifier(true);
  Animation<double>? _covering;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covering = ModalRoute.of(context)?.secondaryAnimation;
    if (identical(covering, _covering)) return;
    _covering?.removeStatusListener(_onCovering);
    _covering = covering?..addStatusListener(_onCovering);
    _onCovering(covering?.status ?? AnimationStatus.dismissed);
  }

  void _onCovering(AnimationStatus status) {
    routeShown.value = status != AnimationStatus.completed;
  }

  @override
  void dispose() {
    _covering?.removeStatusListener(_onCovering);
    routeShown.dispose();
    super.dispose();
  }

  /// [source] while the route is shown. While it is covered, the stream keeps
  /// its last value for its listener and cancels [source]; once shown again,
  /// it listens to a new [source], which sends a fresh value.
  Stream<E> whileShown<E>(Stream<E> Function() source) {
    StreamSubscription<E>? subscription;
    late final StreamController<E> controller;
    void sync() {
      final listen = routeShown.value && controller.hasListener;
      if (listen && subscription == null) {
        subscription = source().listen(controller.add, onError: controller.addError);
      } else if (!listen && subscription != null) {
        unawaited(subscription!.cancel());
        subscription = null;
      }
    }

    controller = StreamController<E>(
      onListen: () {
        routeShown.addListener(sync);
        sync();
      },
      onCancel: () {
        routeShown.removeListener(sync);
        final active = subscription;
        subscription = null;
        return active?.cancel();
      },
    );
    return controller.stream;
  }
}
