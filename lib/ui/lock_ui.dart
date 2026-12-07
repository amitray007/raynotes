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
