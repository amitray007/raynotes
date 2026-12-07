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
  final password = await showCupertinoDialog<String>(
    context: context,
    builder: (_) => const _SetPasswordDialog(),
  );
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

Future<void> showWrongPassword(BuildContext context) => showCupertinoDialog<void>(
  context: context,
  builder: (context) => CupertinoAlertDialog(
    title: const Text('Wrong Password'),
    content: const Text('That password does not open this note.'),
    actions: [
      CupertinoDialogAction(
        isDefaultAction: true,
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('OK'),
      ),
    ],
  ),
);

class _SetPasswordDialog extends StatefulWidget {
  const _SetPasswordDialog();

  @override
  State<_SetPasswordDialog> createState() => _SetPasswordDialogState();
}

class _SetPasswordDialogState extends State<_SetPasswordDialog> {
  final _password = TextEditingController();
  final _verify = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    _verify.dispose();
    super.dispose();
  }

  bool get _valid => _password.text.isNotEmpty && _password.text == _verify.text;

  @override
  Widget build(BuildContext context) {
    return CupertinoAlertDialog(
      title: const Text('Set Password'),
      content: Column(
        children: [
          const Text(
            'Locked notes use this password on all your devices. If you forget it, '
            'locked notes cannot be opened.',
          ),
          const SizedBox(height: 12),
          CupertinoTextField(
            controller: _password,
            placeholder: 'Password',
            obscureText: true,
            autocorrect: false,
            autofocus: true,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          CupertinoTextField(
            controller: _verify,
            placeholder: 'Verify',
            obscureText: true,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (_valid) Navigator.of(context).pop(_password.text);
            },
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: _valid ? () => Navigator.of(context).pop(_password.text) : null,
          child: const Text('Done'),
        ),
      ],
    );
  }
}
