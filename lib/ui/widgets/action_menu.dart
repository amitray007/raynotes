import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import 'dialogs.dart';
import 'glass.dart';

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
    this.onClose,
    this.alignment,
    this.border,
    this.surfaceColor,
    this.itemInset = 0,
  });

  final List<MenuAction<T>> actions;

  /// Choices drawn as one row of icons with captions above [actions].
  final List<MenuAction<T>> header;
  final ValueChanged<T> onSelected;
  final Widget Function(BuildContext context, VoidCallback open) builder;

  /// Runs just before the menu opens, for state the menu would disturb.
  final VoidCallback? onOpen;

  /// Runs when an open menu begins to close.
  final VoidCallback? onClose;

  /// Where the menu sits against a wide trigger. Null lets the package choose.
  final lg.GlassMenuAlignment? alignment;

  final BorderSide? border;

  /// Optional solid fill for menus that cover readable content.
  final Color? surfaceColor;

  /// Extra space at the left and right edges of the menu rows.
  final double itemInset;

  @override
  State<ActionMenu<T>> createState() => _ActionMenuState<T>();
}

class _ActionMenuState<T> extends State<ActionMenu<T>> {
  static const _menuRadius = 30.0;
  static const _headerHeight = 77.0;
  static const _platterInset = 8.0;
  final _controller = lg.GlassMenuController();

  @override
  Widget build(BuildContext context) {
    final dark = lg.GlassTheme.brightnessOf(context) == Brightness.dark;
    final fill = dark ? const Color(0xFF28282A) : const Color(0xFFFCFCFD);
    final separator = dark ? const Color(0x19FFFFFF) : const Color(0x11000000);
    final inChromeGroup = context.findAncestorWidgetOfExactType<GlassButtonGroup>() != null;

    final strings = context.l10n;
    final width = strings.localeName == 'en' ? 250.0 : 310.0;
    return lg.GlassMenu(
      menuWidth: width.clamp(0.0, MediaQuery.sizeOf(context).width),
      menuSemanticLabel: strings.menu,
      autoAdjustToScreen: true,
      menuPadding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      revealContentWithPlatter: true,
      useRootOverlay: true,
      menuAlignment: widget.alignment,
      // Cover the group's tighter corner so its rim can't show around the menu.
      anchorOutset: inChromeGroup ? _platterInset : 0,
      menuBorderRadius: _menuRadius,
      itemInset: widget.itemInset,
      itemVerticalInset: _platterInset,
      itemBorderRadius: _menuRadius - _platterInset,
      // A non-null color keeps the rows adjacent. Draw lines only at explicit group breaks.
      rowSeparatorColor: const Color(0x00000000),
      quality: overlayGlassQuality,
      settings: lg.LiquidGlassSettings(
        // Translucent, so the page shows through the blur as in iOS 27.
        glassColor: fill.withValues(alpha: 0.72),
        thickness: 12,
        blur: 20,
        lightIntensity: 0,
        shadow: const [],
      ),
      // Frosted overlays keep their blur too; only Reduce Transparency and
      // menus over readable content draw solid.
      opaqueColor: opaqueOverlayColor(context) ?? widget.surfaceColor,
      border:
          widget.border ??
          BorderSide(color: dark ? const Color(0x38FFFFFF) : const Color(0x24000000), width: 0.7),
      morphSpeed: lg.MorphSpeed.fast,
      stretch: 0,
      interactionScale: 1,
      enableInteractionGlow: false,
      controller: _controller,
      onClose: widget.onClose,
      items: [
        if (widget.header.isNotEmpty) ...[
          _headerRow(context),
          lg.GlassMenuDivider(height: 11, indent: 16, color: separator),
        ],
        ..._items(widget.actions, separator),
      ],
      triggerBuilder: (context, toggle) => widget.builder(context, () {
        widget.onOpen?.call();
        toggle();
      }),
    );
  }

  Widget _headerRow(BuildContext context) {
    final colors = NotesColors.of(context);
    return PreferredSize(
      preferredSize: const Size.fromHeight(_headerHeight),
      child: RepaintBoundary(
        child: SizedBox(
          height: _headerHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                for (final action in widget.header)
                  Expanded(
                    child: Semantics(
                      button: true,
                      enabled: action.enabled,
                      label: action.label,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: action.enabled
                            ? () {
                                _controller.close();
                                widget.onSelected(action.value);
                              }
                            : null,
                        child: Opacity(
                          opacity: action.enabled ? 1 : 0.4,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(action.icon, size: 22, color: colors.label),
                              const SizedBox(height: 4),
                              Text(
                                action.label,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: NotesText.caption.copyWith(color: colors.label),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _items(List<MenuAction<T>> actions, Color separator, {bool submenu = false}) {
    final showLeadingCheck = submenu && actions.any((action) => action.checked);
    return [
      for (final action in actions) ...[
        if (action.dividerBefore) lg.GlassMenuDivider(height: 21, indent: 16, color: separator),
        lg.GlassMenuItem(
          title: action.label,
          enabled: action.enabled,
          subtitle: action.subtitle,
          height: action.subtitle == null ? 42 : 60,
          enablePressScale: false,
          highlightInset: (_platterInset - widget.itemInset).clamp(0.0, _platterInset),
          icon: _itemIcon(action, showLeadingCheck),
          isDestructive: action.destructive,
          trailing: action.checked && (!showLeadingCheck || action.icon != null)
              ? const Icon(CupertinoIcons.checkmark_alt, size: 18)
              : action.submenu != null && Directionality.of(context) == TextDirection.rtl
              ? const Icon(CupertinoIcons.chevron_left, size: 16)
              : null,
          semanticsSelected: action.checked ? true : null,
          submenu: action.submenu == null
              ? null
              : _items(action.submenu!, separator, submenu: true),
          onTap: () => widget.onSelected(action.value),
        ),
      ],
    ];
  }

  Widget? _itemIcon(MenuAction<T> action, bool showLeadingCheck) {
    if (action.icon case final icon?) return Icon(icon);
    if (!showLeadingCheck) return null;
    return action.checked
        ? const Icon(CupertinoIcons.checkmark_alt, size: 16)
        : const SizedBox(width: 16);
  }
}
