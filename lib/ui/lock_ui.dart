import 'package:flutter/cupertino.dart';

import '../app.dart';
import 'widgets/dialogs.dart';

/// Makes sure the notes password is known for this session: asks for it and
/// checks it against a locked note, or, when no note is locked yet, sets a
/// new one. Returns false when the person cancels or the password is wrong.
Future<bool> ensureNotesPassword(BuildContext context) async {
  final scope = AppScope.of(context);
  if (scope.locker.isUnlocked) return true;
  final existing = await scope.store.anyLockedNote();
  if (!context.mounted) return false;
  if (existing != null) {
    final password = await askNotesPassword(context);
    if (password == null || !context.mounted) return false;
    if (await scope.locker.unlock(existing.lock!, password) != null) return true;
    if (context.mounted) await showWrongPassword(context);
    return false;
  }
  final password = await _setNotesPassword(context);
  if (password == null) return false;
  scope.locker.setPassword(password);
  return true;
}

Future<String?> askNotesPassword(BuildContext context) => promptForText(
  context,
  title: 'Enter Password',
  message: 'Locked notes use your notes password.',
  placeholder: 'Password',
  confirmLabel: 'OK',
  secure: true,
);

Future<void> showWrongPassword(BuildContext context) =>
    showNotice(context, title: 'Wrong Password', message: 'That password does not open this note.');

Future<String?> _setNotesPassword(BuildContext context) async {
  final values = await showFieldsDialog(
    context,
    title: 'Set Password',
    message:
        'Locked notes use this password on all your devices. If you forget it, '
        'locked notes cannot be opened.',
    fields: const [
      DialogField(placeholder: 'Password', secure: true),
      DialogField(placeholder: 'Verify', secure: true),
    ],
    confirmLabel: 'Done',
    isValid: (v) => v[0].isNotEmpty && v[0] == v[1],
  );
  return values?.first;
}

/// Asks for the old password and a new one, then re-seals every locked note.
/// Returns true when the password changed.
Future<bool> changeNotesPassword(BuildContext context) async {
  final scope = AppScope.of(context);
  final values = await showFieldsDialog(
    context,
    title: 'Change Password',
    message: 'Locked notes use the new password on all your devices.',
    fields: const [
      DialogField(placeholder: 'Old Password', secure: true),
      DialogField(placeholder: 'New Password', secure: true),
      DialogField(placeholder: 'Verify', secure: true),
    ],
    confirmLabel: 'Done',
    isValid: (v) => v.every((value) => value.isNotEmpty) && v[1] == v[2],
  );
  if (values == null) return false;
  final changed = await scope.locker.changePassword(scope.store, values[0], values[1]);
  if (!changed && context.mounted) {
    await showWrongPassword(context);
    return false;
  }
  scope.sync.noteLocalChange();
  return true;
}
