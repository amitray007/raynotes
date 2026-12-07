import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import 'dialogs.dart';

/// A glass menu that morphs out of its trigger. [builder] draws the trigger and
/// gets a callback that opens the menu; [onSelected] gets the chosen value.
class ActionMenu<T> extends StatelessWidget {
  const ActionMenu({
    super.key,
    required this.actions,
    required this.onSelected,
    required this.builder,
    this.onOpen,
    this.alignment,
  });

  final List<MenuAction<T>> actions;
  final ValueChanged<T> onSelected;
  final Widget Function(BuildContext context, VoidCallback open) builder;

  /// Runs just before the menu opens, for state the menu would disturb.
  final VoidCallback? onOpen;

  /// Where the menu sits against a wide trigger. Null lets the package choose.
  final lg.GlassMenuAlignment? alignment;

  @override
  Widget build(BuildContext context) {
    return lg.GlassMenu(
      autoAdjustToScreen: true,
      useRootOverlay: true,
      menuAlignment: alignment,
      items: _items(actions),
      triggerBuilder: (context, toggle) => builder(context, () {
        onOpen?.call();
        toggle();
      }),
    );
  }

  List<Widget> _items(List<MenuAction<T>> actions) => [
    for (final action in actions) ...[
      if (action.dividerBefore) const lg.GlassMenuDivider(),
      lg.GlassMenuItem(
        title: action.label,
        subtitle: action.subtitle,
        icon: action.icon == null ? null : Icon(action.icon),
        isDestructive: action.destructive,
        trailing: action.checked ? const Icon(CupertinoIcons.checkmark_alt, size: 18) : null,
        semanticsSelected: action.checked ? true : null,
        submenu: action.submenu == null ? null : _items(action.submenu!),
        onTap: () => onSelected(action.value),
      ),
    ],
  ];
}
