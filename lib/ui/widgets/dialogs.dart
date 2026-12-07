import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../theme/tokens.dart';

/// Asks for one line of text, like the Notes "New Folder" alert.
Future<String?> promptForText(
  BuildContext context, {
  required String title,
  String? message,
  String initial = '',
  String placeholder = 'Name',
  String confirmLabel = 'Save',
  bool secure = false,
}) {
  final controller = TextEditingController(text: initial);
  return showCupertinoDialog<String>(
    context: context,
    builder: (context) => CupertinoAlertDialog(
      title: Text(title),
      content: Column(
        children: [
          if (message != null) Text(message),
          const SizedBox(height: 12),
          CupertinoTextField(
            controller: controller,
            placeholder: placeholder,
            autofocus: true,
            obscureText: secure,
            autocorrect: !secure,
            textCapitalization: secure ? TextCapitalization.none : TextCapitalization.sentences,
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ValueListenableBuilder(
          valueListenable: controller,
          builder: (context, value, _) => CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: value.text.trim().isEmpty
                ? null
                : () => Navigator.of(context).pop(controller.text),
            child: Text(confirmLabel),
          ),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}

Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  required String message,
  required String actionLabel,
}) async {
  final result = await showCupertinoDialog<bool>(
    context: context,
    builder: (context) => CupertinoAlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(actionLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// One choice in an [showActionMenu] sheet.
class MenuAction<T> {
  const MenuAction(
    this.value,
    this.label, {
    this.icon,
    this.destructive = false,
    this.checked = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;
  final bool checked;
}

/// An iOS action sheet. Returns the chosen value, or null when dismissed.
Future<T?> showActionMenu<T>(
  BuildContext context, {
  required List<MenuAction<T>> actions,
  String? title,
}) {
  final colors = NotesColors.of(context);
  // Sheets do not move above the keyboard, so it closes first.
  SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  return showCupertinoModalPopup<T>(
    context: context,
    builder: (context) => CupertinoActionSheet(
      title: title == null ? null : Text(title),
      actions: [
        for (final action in actions)
          CupertinoActionSheetAction(
            isDestructiveAction: action.destructive,
            onPressed: () => Navigator.of(context).pop(action.value),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (action.checked)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Icon(CupertinoIcons.checkmark_alt, size: 18, color: colors.accent),
                  ),
                Text(action.label),
              ],
            ),
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ),
  );
}
