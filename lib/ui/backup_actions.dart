import 'dart:async' show DeferredLoadException;
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../l10n/strings.dart';
import '../app.dart';
import '../data/backup.dart' deferred as backup;
import '../data/models.dart';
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
    var missingMedia = 0;
    final data = backup.backupBytes(
      scope.store,
      now: now,
      onOmittedDrafts: (count) => omittedDrafts = count,
      onMissingMedia: (count) => missingMedia = count,
    );
    final fileName = backup.backupFileName(now);
    if (!kIsWeb && FilePicker.supportsSaveFileFromStream) {
      final saved = await FilePicker.saveFileFromStream(
        fileName: fileName,
        data: data,
        dialogTitle: strings.exportBackup,
      );
      if (saved == null) return;
    } else {
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in data) {
        buffer.add(chunk);
      }
      final destination = await FilePicker.saveFile(
        dialogTitle: strings.exportBackup,
        fileName: fileName,
        bytes: buffer.takeBytes(),
      );
      if (!kIsWeb && destination == null) return;
    }
    await scope.store.writeMeta('backup.lastExport', now.millisecondsSinceEpoch);
    if (context.mounted) {
      await announceBackupSaved(
        context,
        backupGaps(strings, omittedDrafts: omittedDrafts, missingMedia: missingMedia),
      );
    }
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

/// What a backup does not hold, or null when it holds everything.
String? backupGaps(
  AppLocalizations strings, {
  required int omittedDrafts,
  required int missingMedia,
}) {
  final gaps = [
    if (omittedDrafts > 0) strings.backupSkippedDrafts(omittedDrafts),
    if (missingMedia > 0) strings.backupSkippedMedia(missingMedia),
  ];
  return gaps.isEmpty ? null : gaps.join(' ');
}

Future<void> announceBackupSaved(BuildContext context, String? gaps) async {
  if (gaps == null) {
    showToast(context, context.l10n.backupSaved);
  } else {
    await showNotice(context, title: context.l10n.backupSaved, message: gaps);
  }
}

/// Picks a backup, asks, then merges it into the notes on this device.
Future<void> importBackup(BuildContext context) async {
  final PlatformFile? picked;
  try {
    picked = await FilePicker.pickFile();
  } catch (_) {
    if (context.mounted) {
      await showNotice(context, title: context.l10n.couldntOpenFilePicker);
    }
    return;
  }
  if (picked == null || !context.mounted) return;
  await restoreBackupFrom(
    context,
    title: context.l10n.importBackupPrompt,
    open: picked.readAsByteStream,
  );
}

enum _RestoreMode { merge, copies }

Future<void> restoreBackupFrom(
  BuildContext context, {
  required String title,
  required Stream<List<int>> Function() open,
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
  if (mode == null) return;
  var skipLocked = false;
  while (true) {
    if (!context.mounted) return;
    final bool wrongPassword;
    try {
      final changed = await _restore(
        context,
        open,
        asNew: mode == _RestoreMode.copies,
        skipLocked: skipLocked,
      );
      scope.sync.noteLocalChange();
      if (context.mounted) {
        showToast(
          context,
          changed == 0 ? context.l10n.alreadyUpToDate : context.l10n.backupRestored,
        );
      }
      return;
    } on BackupRestoreCancelled {
      wrongPassword = false;
    } on WrongBackupPassword {
      wrongPassword = true;
    } on DeferredLoadException {
      if (context.mounted) showToast(context, context.l10n.couldntLoadBackup);
      return;
    } on FormatException catch (e) {
      if (context.mounted) {
        await showNotice(
          context,
          title: context.l10n.couldntRestore,
          message: backupErrorText(context.l10n, e.message),
        );
      }
      return;
    } catch (_) {
      if (context.mounted) await showNotice(context, title: context.l10n.couldntRestoreBackup);
      return;
    }
    if (!context.mounted) return;
    final skip = await _askToSkipLockedNotes(context, wrongPassword: wrongPassword);
    if (skip == null) return;
    skipLocked = skip;
  }
}

Future<int> _restore(
  BuildContext context,
  Stream<List<int>> Function() open, {
  required bool asNew,
  required bool skipLocked,
}) async {
  final scope = AppScope.of(context);
  await backup.loadLibrary();
  Future<bool> currentPassword() async => context.mounted && await ensureNotesPassword(context);
  Future<String?> backupPassword(Note _) async => context.mounted
      ? promptForText(
          context,
          title: context.l10n.backupPassword,
          message: context.l10n.enterTheNotesPasswordFromTheBackupMessage,
          placeholder: context.l10n.password,
          confirmLabel: context.l10n.restore,
          secure: true,
        )
      : null;
  return kIsWeb
      ? backup.restoreBackup(
          scope.store,
          await utf8.decoder.bind(open()).join(),
          asNew: asNew,
          skipLocked: skipLocked,
          locker: scope.locker,
          requestCurrentPassword: currentPassword,
          requestBackupPassword: backupPassword,
        )
      : backup.restoreBackupStream(
          scope.store,
          open(),
          asNew: asNew,
          skipLocked: skipLocked,
          locker: scope.locker,
          requestCurrentPassword: currentPassword,
          requestBackupPassword: backupPassword,
        );
}

/// True restores the notes that are not locked, false asks for the password
/// again, and null ends the restore.
Future<bool?> _askToSkipLockedNotes(BuildContext context, {required bool wrongPassword}) {
  void close([bool? skip]) => Navigator.of(context, rootNavigator: true).pop(skip);
  return lg.GlassDialog.show<bool>(
    context: context,
    title: wrongPassword ? context.l10n.wrongPassword : context.l10n.backupPassword,
    message: context.l10n.lockedNotesNeedPassword,
    barrierDismissible: true,
    actions: [
      lg.GlassDialogAction(label: context.l10n.cancel, onPressed: close),
      lg.GlassDialogAction(label: context.l10n.skipLockedNotes, onPressed: () => close(true)),
      lg.GlassDialogAction(
        label: context.l10n.tryAgainAction,
        isPrimary: true,
        onPressed: () => close(false),
      ),
    ],
  );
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
