import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../theme/tokens.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../l10n/strings.dart';

// Dialogs sit above a dimmed page and only need a frosted backdrop.
const _dialogGlassQuality = lg.GlassQuality.minimal;

final _fieldsDialogScale = Tween<double>(
  begin: 1.06,
  end: 1,
).chain(CurveTween(curve: Curves.easeOutCubic));

/// One choice in a menu: [showActionMenu] or an anchored `ActionMenu`.
class MenuAction<T> {
  const MenuAction(
    this.value,
    this.label, {
    this.icon,
    this.destructive = false,
    this.checked = false,
    this.enabled = true,
    this.submenu,
    this.dividerBefore = false,
    this.subtitle,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;
  final bool checked;
  final bool enabled;

  /// Choices that open as a card over the menu; only anchored menus show them.
  final List<MenuAction<T>>? submenu;

  /// Draws a separator above this row in an anchored menu.
  final bool dividerBefore;

  /// A second line under the label in an anchored menu, such as the current value.
  final String? subtitle;
}

/// One text line in a [showFieldsDialog].
class DialogField {
  const DialogField({this.placeholder, this.initial = '', this.secure = false});

  final String? placeholder;
  final String initial;
  final bool secure;
}

/// Asks for one line of text, like the Notes "New Folder" alert.
Future<String?> promptForText(
  BuildContext context, {
  required String title,
  String? message,
  String initial = '',
  String? placeholder,
  String? confirmLabel,
  bool secure = false,
}) async {
  final values = await showFieldsDialog(
    context,
    title: title,
    message: message,
    fields: [DialogField(placeholder: placeholder, initial: initial, secure: secure)],
    confirmLabel: confirmLabel,
    isValid: (values) => values.first.trim().isNotEmpty,
  );
  return values?.first;
}

/// A glass alert with text fields. The confirm button stays disabled until
/// [isValid] accepts the values; returns them, or null when cancelled.
Future<List<String>?> showFieldsDialog(
  BuildContext context, {
  required String title,
  String? message,
  required List<DialogField> fields,
  required bool Function(List<String> values) isValid,
  String? confirmLabel,
}) {
  final reduceMotion = lg.GlassAccessibilityData.read(context).reduceMotion;
  return showGeneralDialog<List<String>>(
    context: context,
    barrierDismissible: true,
    barrierLabel: context.l10n.dismiss,
    barrierColor: const Color(0x66000000),
    transitionDuration: reduceMotion ? Duration.zero : const Duration(milliseconds: 160),
    transitionBuilder: (context, animation, _, child) => reduceMotion
        ? child
        : ScaleTransition(
            scale: animation.drive(_fieldsDialogScale),
            child: RepaintBoundary(child: child),
          ),
    pageBuilder: (context, _, _) => _FieldsDialog(
      title: title,
      message: message,
      fields: fields,
      isValid: isValid,
      confirmLabel: confirmLabel ?? context.l10n.save,
    ),
  );
}

class _FieldsDialog extends StatefulWidget {
  const _FieldsDialog({
    required this.title,
    required this.message,
    required this.fields,
    required this.isValid,
    required this.confirmLabel,
  });

  final String title;
  final String? message;
  final List<DialogField> fields;
  final bool Function(List<String>) isValid;
  final String confirmLabel;

  @override
  State<_FieldsDialog> createState() => _FieldsDialogState();
}

class _FieldsDialogState extends State<_FieldsDialog> {
  late final _controllers = [
    for (final field in widget.fields) TextEditingController(text: field.initial),
  ];

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  List<String> get _values => [for (final c in _controllers) c.text];

  bool get _valid => widget.isValid(_values);
  late bool _confirmEnabled = _valid;

  void _updateValidity(String _) {
    final valid = _valid;
    if (valid != _confirmEnabled) setState(() => _confirmEnabled = valid);
  }

  void _submit() {
    if (_valid) Navigator.of(context).pop(_values);
  }

  @override
  Widget build(BuildContext context) {
    final last = widget.fields.length - 1;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Center(
        child: SingleChildScrollView(
          child: lg.GlassDialog(
            title: widget.title,
            quality: _dialogGlassQuality,
            message: widget.message,
            content: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, field) in widget.fields.indexed) ...[
                    if (index > 0) const SizedBox(height: 8),
                    ValueListenableBuilder(
                      valueListenable: _controllers[index],
                      // A secure field keeps its name on the editable semantics node
                      // while its value changes from empty to obscured text.
                      builder: (context, value, child) => MergeSemantics(
                        child: Semantics(
                          label: field.secure || value.text.isNotEmpty
                              ? (field.placeholder ?? context.l10n.name)
                              : null,
                          child: child,
                        ),
                      ),
                      child: CupertinoTextField(
                        controller: _controllers[index],
                        placeholder: field.secure ? null : (field.placeholder ?? context.l10n.name),
                        prefix: field.secure
                            ? ExcludeSemantics(
                                child: Padding(
                                  padding: const EdgeInsetsDirectional.only(start: 8),
                                  child: Text(
                                    field.placeholder ?? context.l10n.name,
                                    style: NotesText.footnote.copyWith(
                                      color: NotesColors.of(context).secondaryLabel,
                                    ),
                                  ),
                                ),
                              )
                            : null,
                        autofocus: index == 0,
                        obscureText: field.secure,
                        autocorrect: !field.secure,
                        enableSuggestions: !field.secure,
                        textCapitalization: field.secure
                            ? TextCapitalization.none
                            : TextCapitalization.sentences,
                        decoration: BoxDecoration(
                          color: const Color(0x1F767680),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        onChanged: _updateValidity,
                        onSubmitted: index == last ? (_) => _submit() : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              lg.GlassDialogAction(
                label: context.l10n.cancel,
                onPressed: () => Navigator.of(context).pop(),
              ),
              lg.GlassDialogAction(
                label: widget.confirmLabel,
                isPrimary: true,
                onPressed: _confirmEnabled ? _submit : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  required String message,
  required String actionLabel,
}) async {
  final result = await lg.GlassDialog.show<bool>(
    context: context,
    title: title,
    message: message,
    barrierDismissible: true,
    barrierColor: NotesColors.of(context).previewScrim,
    quality: _dialogGlassQuality,
    actions: [
      lg.GlassDialogAction(
        label: context.l10n.cancel,
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
      ),
      lg.GlassDialogAction(
        label: actionLabel,
        isDestructive: true,
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(true),
      ),
    ],
  );
  return result ?? false;
}

/// A glass alert with one OK button.
Future<void> showNotice(BuildContext context, {required String title, String? message}) =>
    lg.GlassDialog.show<void>(
      context: context,
      title: title,
      message: message,
      barrierDismissible: true,
      quality: _dialogGlassQuality,
      actions: [
        lg.GlassDialogAction(
          label: context.l10n.ok,
          isPrimary: true,
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
        ),
      ],
    );

/// A glass confirmation dialog listing [actions]. Returns the chosen value,
/// or null when dismissed. Menus that hang off a button use `ActionMenu`.
Future<T?> showActionMenu<T>(
  BuildContext context, {
  required List<MenuAction<T>> actions,
  String? title,
}) async {
  // The dialog does not move above the keyboard, so it closes first.
  SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  T? chosen;
  await lg.showGlassConfirmationDialog<void>(
    context: context,
    title: title,
    quality: _dialogGlassQuality,
    actions: [
      for (final action in actions)
        lg.GlassConfirmationDialogAction(
          label: action.label,
          isDestructive: action.destructive,
          icon: action.checked ? const Icon(CupertinoIcons.checkmark_alt, size: 18) : null,
          onPressed: action.enabled ? () => chosen = action.value : null,
        ),
    ],
  );
  return chosen;
}
