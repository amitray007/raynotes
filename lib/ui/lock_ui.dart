import 'package:flutter/cupertino.dart';

import '../l10n/strings.dart';
import '../app.dart';
import '../data/note_lock.dart';
import '../data/store.dart';
import 'note_actions.dart' show showToast;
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

Future<void> recoverLockedNotes(BuildContext context) async {
  final scope = AppScope.of(context);
  final recoveries = await scope.store.lockRecoveries();
  if (!context.mounted) return;
  if (recoveries.isEmpty) {
    await showNotice(context, title: context.l10n.noLockedNotesToRecover);
    return;
  }
  final index = await showActionMenu<int>(
    context,
    title: context.l10n.recoverLockedNotes,
    actions: [
      for (final (index, recovery) in recoveries.indexed)
        MenuAction(
          index,
          recovery.note.title.isEmpty ? context.l10n.lockedNote : recovery.note.title,
          subtitle: recovery.fromSync ? context.l10n.unsyncedVersion : context.l10n.syncedVersion,
          icon: CupertinoIcons.lock,
        ),
    ],
  );
  if (index == null || !context.mounted) return;
  final recovery = recoveries[index];
  if (recovery.note.lock?[deviceDraftLockKey] == true &&
      !await _chooseDeviceDraftAction(context, recovery)) {
    return;
  }
  if (!context.mounted || !await ensureNotesPassword(context) || !context.mounted) return;
  var cancelled = false;
  if (await scope.locker.recoverLockedNote(
    scope.store,
    recovery,
    null,
    requestPreviousPassword: () async {
      if (!context.mounted) return null;
      final password = await promptForText(
        context,
        title: context.l10n.previousPassword,
        message: context.l10n.enterThePasswordUsedToLockThisMessage,
        placeholder: context.l10n.password,
        confirmLabel: context.l10n.continueLabel,
        secure: true,
      );
      cancelled = password == null;
      return password;
    },
  )) {
    scope.sync.noteLocalChange();
    if (context.mounted) showToast(context, context.l10n.lockedNoteRecovered);
  } else if (context.mounted && !cancelled) {
    await showNotice(
      context,
      title: context.l10n.couldntRecoverNote,
      message: context.l10n.theRecoveryCouldNotBeOpenedTryAgain,
    );
  }
}

// Device draft copy for the localization pass.
const _deviceDraftTitle = 'Device-Only Draft';
const _draftNeedsOriginalDevice = 'This draft can only open on the device where you wrote it.';
const _recoverDraftLabel = 'Recover Draft';
const _discardDraftLabel = 'Discard Draft';
const _discardDraftTitle = 'Discard Draft?';
const _discardDraftMessage = 'This permanently removes the draft from this device.';

enum _DraftAction { recover, discard }

Future<bool> _chooseDeviceDraftAction(BuildContext context, LockRecovery recovery) async {
  final scope = AppScope.of(context);
  final available = await scope.locker.canOpenDeviceDraft(scope.store, recovery);
  if (!context.mounted) return false;
  final action = await showActionMenu<_DraftAction>(
    context,
    title: available ? _deviceDraftTitle : _draftNeedsOriginalDevice,
    actions: [
      if (available) const MenuAction(_DraftAction.recover, _recoverDraftLabel),
      const MenuAction(_DraftAction.discard, _discardDraftLabel, destructive: true),
    ],
  );
  if (action == _DraftAction.recover) return true;
  if (action != _DraftAction.discard || !context.mounted) return false;
  if (await confirmDestructive(
    context,
    title: _discardDraftTitle,
    message: _discardDraftMessage,
    actionLabel: _discardDraftLabel,
  )) {
    await scope.store.discardDeviceDraft(recovery);
  }
  return false;
}

Future<String?> askNotesPassword(BuildContext context) => promptForText(
  context,
  title: context.l10n.enterPassword,
  placeholder: context.l10n.password,
  confirmLabel: context.l10n.ok,
  secure: true,
);

Future<void> showWrongPassword(BuildContext context) =>
    showNotice(context, title: context.l10n.wrongPassword);

Future<void> _showChangedDuringUnlock(BuildContext context) => showNotice(
  context,
  title: context.l10n.passwordChanged,
  message: context.l10n.tryAgainWithTheCurrentNotesPassword,
);

Future<String?> _setNotesPassword(BuildContext context) async {
  final values = await showFieldsDialog(
    context,
    title: context.l10n.setPassword,
    message: context.l10n.passwordWarning,
    fields: [
      DialogField(placeholder: context.l10n.password, secure: true),
      DialogField(placeholder: context.l10n.verify, secure: true),
    ],
    confirmLabel: context.l10n.done,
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
    title: context.l10n.changePassword,
    fields: [
      DialogField(placeholder: context.l10n.oldPassword, secure: true),
      DialogField(placeholder: context.l10n.newPassword, secure: true),
      DialogField(placeholder: context.l10n.verify, secure: true),
    ],
    confirmLabel: context.l10n.done,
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
        title: context.l10n.someNotesUseADifferentPassword,
        message: context.l10n.differentPasswordsHelp,
      );
    case PasswordChange.conflict:
      await showNotice(
        context,
        title: context.l10n.notesChangedWhileSaving,
        message: context.l10n.tryChangingYourPasswordAgain,
      );
  }
  return false;
}
