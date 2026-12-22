import 'package:flutter/widgets.dart';

/// Lets Back end a mode of the page, such as selection, before it leaves the page.
class BackEndsMode extends StatelessWidget {
  const BackEndsMode({super.key, required this.active, required this.onEnd, required this.child});

  final bool active;
  final VoidCallback onEnd;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !active,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || !active) return;
      // An open menu adds local history to this route. Back closes it first.
      if (ModalRoute.of(context)?.willHandlePopInternally == true) {
        Navigator.of(context).pop();
      } else {
        onEnd();
      }
    },
    child: child,
  );
}
