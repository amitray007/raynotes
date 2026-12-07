import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Material, MaterialType;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../theme/tokens.dart';
import 'dialogs.dart';

/// A glass menu that morphs out of its trigger. [builder] draws the trigger and
/// gets a callback that opens the menu; [onSelected] gets the chosen value.
class ActionMenu<T> extends StatefulWidget {
  const ActionMenu({
    super.key,
    required this.actions,
    this.header = const [],
    required this.onSelected,
    required this.builder,
    this.onOpen,
    this.alignment,
  });

  final List<MenuAction<T>> actions;

  /// Choices drawn as one row of icons with captions above [actions].
  final List<MenuAction<T>> header;
  final ValueChanged<T> onSelected;
  final Widget Function(BuildContext context, VoidCallback open) builder;

  /// Runs just before the menu opens, for state the menu would disturb.
  final VoidCallback? onOpen;

  /// Where the menu sits against a wide trigger. Null lets the package choose.
  final lg.GlassMenuAlignment? alignment;

  @override
  State<ActionMenu<T>> createState() => _ActionMenuState<T>();
}

class _ActionMenuState<T> extends State<ActionMenu<T>> {
  final _controller = lg.GlassMenuController();

  @override
  Widget build(BuildContext context) {
    return lg.GlassMenu(
      autoAdjustToScreen: true,
      useRootOverlay: true,
      menuAlignment: widget.alignment,
      controller: _controller,
      items: [
        if (widget.header.isNotEmpty) ...[_headerRow(context), const lg.GlassMenuDivider()],
        ..._items(widget.actions),
      ],
      triggerBuilder: (context, toggle) => widget.builder(context, () {
        widget.onOpen?.call();
        toggle();
      }),
    );
  }

  Widget _headerRow(BuildContext context) {
    final colors = NotesColors.of(context);
    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            for (final action in widget.header)
              Expanded(
                child: Semantics(
                  button: true,
                  label: action.label,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _controller.close();
                      widget.onSelected(action.value);
                    },
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(action.icon, size: 22, color: colors.label),
                        const SizedBox(height: 4),
                        Text(action.label, style: NotesText.caption.copyWith(color: colors.label)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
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
        onTap: () => widget.onSelected(action.value),
      ),
    ],
  ];
}
