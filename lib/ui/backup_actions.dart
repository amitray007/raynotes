import 'dart:async' show DeferredLoadException;
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../l10n/strings.dart';
import '../app.dart';
import '../data/backup.dart' deferred as backup;
import '../data/note_lock.dart';
import 'lock_ui.dart';
import 'note_actions.dart' show showToast;
import 'widgets/dialogs.dart';

/// Saves every note, folder and photo to one `.raynotes` file: a download on
/// the web, a save dialog on Android.
Future<void> exportBackup(BuildContext context) async {
  final scope = AppScope.of(context);
  final now = DateTime.now();
  final strings = context.l10n;
  try {
    await backup.loadLibrary();
    var omittedDrafts = 0;
    final text = await backup.createBackup(
      scope.store,
      now: now,
      onOmittedDrafts: (count) {
        omittedDrafts = count;
      },
    );
    final bytes = Uint8List.fromList(utf8.encode(text));
    final path = await FilePicker.platform.saveFile(
      dialogTitle: strings.exportBackup,
      fileName: backup.backupFileName(now),
      bytes: bytes,
    );
    if (!kIsWeb && path == null) return;
    await scope.store.writeMeta('backup.lastExport', now.millisecondsSinceEpoch);
    if (context.mounted) await announceBackupSaved(context, omittedDrafts);
  } on FormatException catch (e) {
    if (context.mounted) {
      await showNotice(
        context,
        title: context.l10n.couldntSaveBackup,
        message: backupErrorText(context.l10n, e.message),
      );
    }
  } catch (_) {
    if (context.mounted) await showNotice(context, title: context.l10n.couldntSaveBackup);
  }
}

// Device draft backup copy for the localization pass.
String backupDraftNotice(int count) => count == 1
    ? 'Backup skipped one device-only draft. Open Note Lock to recover or discard it.'
    : 'Backup skipped $count device-only drafts. Open Note Lock to recover or discard them.';

Future<void> announceBackupSaved(BuildContext context, int omittedDrafts) async {
  if (omittedDrafts == 0) {
    showToast(context, context.l10n.backupSaved);
  } else {
    await showNotice(
      context,
      title: context.l10n.backupSaved,
      message: backupDraftNotice(omittedDrafts),
    );
  }
}

/// Picks a backup, asks, then merges it into the notes on this device.
Future<void> importBackup(BuildContext context) async {
  final FilePickerResult? picked;
  try {
    picked = await FilePicker.platform.pickFiles(withData: true);
  } catch (_) {
    if (context.mounted) {
      await showNotice(context, title: context.l10n.couldntOpenFilePicker);
    }
    return;
  }
  final bytes = picked?.files.firstOrNull?.bytes;
  if (bytes == null || !context.mounted) return;
  await restoreBackupFrom(
    context,
    title: context.l10n.importBackupPrompt,
    read: () async => utf8.decode(bytes),
  );
}

enum _RestoreMode { merge, copies }

Future<void> restoreBackupFrom(
  BuildContext context, {
  required String title,
  required Future<String> Function() read,
}) async {
  final scope = AppScope.of(context);
  final mode = await lg.GlassDialog.show<_RestoreMode>(
    context: context,
    title: title,
    message: context.l10n.mergeToKeepTheNewestVersionsOrMessage,
    barrierDismissible: true,
    actions: [
      lg.GlassDialogAction(
        label: context.l10n.cancel,
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
      ),
      lg.GlassDialogAction(
        label: context.l10n.restoreAsNewNotes,
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(_RestoreMode.copies),
      ),
      lg.GlassDialogAction(
        label: context.l10n.merge,
        isPrimary: true,
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(_RestoreMode.merge),
      ),
    ],
  );
  if (mode == null || !context.mounted) return;
  try {
    await backup.loadLibrary();
    final changed = await backup.restoreBackup(
      scope.store,
      await read(),
      asNew: mode == _RestoreMode.copies,
      locker: scope.locker,
      requestCurrentPassword: () async => context.mounted && await ensureNotesPassword(context),
      requestBackupPassword: (_) async => context.mounted
          ? promptForText(
              context,
              title: context.l10n.backupPassword,
              message: context.l10n.enterTheNotesPasswordFromTheBackupMessage,
              placeholder: context.l10n.password,
              confirmLabel: context.l10n.restore,
              secure: true,
            )
          : null,
    );
    scope.sync.noteLocalChange();
    if (context.mounted) {
      showToast(context, changed == 0 ? context.l10n.alreadyUpToDate : context.l10n.backupRestored);
    }
  } on BackupRestoreCancelled {
    return;
  } on DeferredLoadException {
    if (context.mounted) showToast(context, context.l10n.couldntLoadBackup);
  } on FormatException catch (e) {
    if (context.mounted) {
      await showNotice(
        context,
        title: context.l10n.couldntRestore,
        message: backupErrorText(context.l10n, e.message),
      );
    }
  } catch (_) {
    if (context.mounted) await showNotice(context, title: context.l10n.couldntRestoreBackup);
  }
}

String? backupErrorText(AppLocalizations strings, String message) => switch (message) {
  'Recover device-only drafts in Note Lock before backing up.' => strings.backupRecoverDrafts,
  'Lock local sync copies before backing up.' => strings.backupLockLocalCopies,
  'This is not a Raynotes backup.' => strings.backupInvalid,
  'This backup comes from a newer version of Raynotes.' => strings.backupNewerVersion,
  'This backup is damaged.' => strings.backupDamaged,
  'Unlock Notes to restore a backup containing locked notes.' => strings.backupUnlockNotes,
  _ => null,
};
