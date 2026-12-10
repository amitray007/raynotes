import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import '../../theme/tokens.dart';

/// Keeps the iOS theme while giving desktop browser lists a draggable thumb.
class DesktopListScrollbar extends StatelessWidget {
  const DesktopListScrollbar({super.key, required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return child;
    switch (defaultTargetPlatform) {
      case TargetPlatform.linux:
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
        return _DesktopScrollbarTrack(controller: controller, child: child);
      case TargetPlatform.android:
      case TargetPlatform.fuchsia:
      case TargetPlatform.iOS:
        return child;
    }
  }
}

class _DesktopScrollbarTrack extends StatefulWidget {
  const _DesktopScrollbarTrack({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  State<_DesktopScrollbarTrack> createState() => _DesktopScrollbarTrackState();
}

class _DesktopScrollbarTrackState extends State<_DesktopScrollbarTrack> {
  final _trackChild = GlobalKey();

  bool _notifyTrack(Notification notification) {
    switch (notification) {
      case ScrollMetricsNotification(depth: 0):
      case ScrollUpdateNotification(depth: 0):
      case OverscrollNotification(depth: 0):
        notification.dispatch(_trackChild.currentContext);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Keep the scrollbar's paint and pointer handlers on the edge of the list.
        NotificationListener<Notification>(onNotification: _notifyTrack, child: widget.child),
        PositionedDirectional(
          top: 0,
          end: 0,
          bottom: 0,
          width: 17,
          child: NotificationListener<Notification>(
            onNotification: (_) => true,
            child: RawScrollbar(
              controller: widget.controller,
              thumbVisibility: true,
              interactive: true,
              thickness: 8,
              crossAxisMargin: 3,
              radius: const Radius.circular(4),
              thumbColor: NotesColors.of(context).label.withValues(alpha: 0.32),
              child: SizedBox.expand(key: _trackChild),
            ),
          ),
        ),
      ],
    );
  }
}
