import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../data/note_lock.dart';
import 'widgets/dialogs.dart';

/// Makes sure the notes password is known for this session: asks for it and
/// checks it against a locked note, or, when no note is locked yet, sets a
/// new one. Returns false when the person cancels or the password is wrong.
Future<bool> ensureNotesPassword(BuildContext context) async {
  final scope = AppScope.of(context);
  final existing = await scope.locker.passwordCheck(scope.store);
  if (!context.mounted) return false;
  if (existing != null) {
    if (await scope.locker.validatePassword(scope.store)) {
      scope.sync.noteLocalChange();
      return true;
    }
    if (!context.mounted) return false;
    final password = await askNotesPassword(context);
    if (password == null || !context.mounted) return false;
    if (await scope.locker.validatePassword(scope.store, password: password)) {
      scope.sync.noteLocalChange();
      return true;
    }
    if (context.mounted) await showWrongPassword(context);
    return false;
  }
  final password = await _setNotesPassword(context);
  if (password == null || !context.mounted) return false;
  if (await scope.locker.configurePassword(scope.store, password)) {
    scope.sync.noteLocalChange();
    return true;
  }
  if (context.mounted) await _showChangedDuringUnlock(context);
  return false;
}

Future<String?> askNotesPassword(BuildContext context) => promptForText(
  context,
  title: 'Enter Password',
  placeholder: 'Password',
  confirmLabel: 'OK',
  secure: true,
);

Future<void> showWrongPassword(BuildContext context) =>
    showNotice(context, title: 'Wrong Password');

Future<void> _showChangedDuringUnlock(BuildContext context) => showNotice(
  context,
  title: 'Password Changed',
  message: 'Try again with the current Notes password.',
);

Future<String?> _setNotesPassword(BuildContext context) async {
  final values = await showFieldsDialog(
    context,
    title: 'Set Password',
    message: 'If you forget this password, you’ll lose access to locked notes.',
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
    fields: const [
      DialogField(placeholder: 'Old Password', secure: true),
      DialogField(placeholder: 'New Password', secure: true),
      DialogField(placeholder: 'Verify', secure: true),
    ],
    confirmLabel: 'Done',
    isValid: (v) => v.every((value) => value.isNotEmpty) && v[1] == v[2],
  );
  if (values == null) return false;
  final outcome = await scope.locker.changePassword(scope.store, values[0], values[1]);
  if (outcome == PasswordChange.changed) {
    scope.sync.noteLocalChange();
    return true;
  }
  if (!context.mounted) return false;
  switch (outcome) {
    case PasswordChange.changed:
      break;
    case PasswordChange.wrongPassword:
      await showWrongPassword(context);
    case PasswordChange.mixedPasswords:
      await showNotice(
        context,
        title: 'Some Notes Use a Different Password',
        message:
            'Open those notes with their original password and remove their locks. '
            'Restore any from Recently Deleted first. Change your password, then lock the notes again.',
      );
    case PasswordChange.conflict:
      await showNotice(
        context,
        title: 'Notes Changed While Saving',
        message: 'Try changing your password again.',
      );
  }
  return false;
}
