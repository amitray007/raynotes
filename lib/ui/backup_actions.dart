import 'dart:async' show DeferredLoadException;
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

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
      dialogTitle: 'Export Backup',
      fileName: backup.backupFileName(now),
      bytes: bytes,
    );
    if (!kIsWeb && path == null) return;
    await scope.store.writeMeta('backup.lastExport', now.millisecondsSinceEpoch);
    if (context.mounted) await announceBackupSaved(context, omittedDrafts);
  } on FormatException catch (e) {
    if (context.mounted) {
      await showNotice(context, title: 'Couldn’t Save Backup', message: e.message);
    }
  } catch (_) {
    if (context.mounted) await showNotice(context, title: 'Couldn’t Save Backup');
  }
}

// Device draft backup copy for the localization pass.
String backupDraftNotice(int count) => count == 1
    ? 'Backup skipped one device-only draft. Open Note Lock to recover or discard it.'
    : 'Backup skipped $count device-only drafts. Open Note Lock to recover or discard them.';

Future<void> announceBackupSaved(BuildContext context, int omittedDrafts) async {
  if (omittedDrafts == 0) {
    showToast(context, 'Backup Saved');
  } else {
    await showNotice(context, title: 'Backup Saved', message: backupDraftNotice(omittedDrafts));
  }
}

/// Picks a backup, asks, then merges it into the notes on this device.
Future<void> importBackup(BuildContext context) async {
  final FilePickerResult? picked;
  try {
    picked = await FilePicker.platform.pickFiles(withData: true);
  } catch (_) {
    if (context.mounted) {
      await showNotice(context, title: 'Couldn’t Open File Picker');
    }
    return;
  }
  final bytes = picked?.files.firstOrNull?.bytes;
  if (bytes == null || !context.mounted) return;
  await restoreBackupFrom(context, action: 'Import', read: () async => utf8.decode(bytes));
}

enum _RestoreMode { merge, copies }

Future<void> restoreBackupFrom(
  BuildContext context, {
  required String action,
  required Future<String> Function() read,
}) async {
  final scope = AppScope.of(context);
  final mode = await lg.GlassDialog.show<_RestoreMode>(
    context: context,
    title: '$action Backup?',
    message:
        'Merge to keep the newest versions, or restore copies to recover older or deleted notes.',
    barrierDismissible: true,
    actions: [
      lg.GlassDialogAction(
        label: 'Cancel',
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
      ),
      lg.GlassDialogAction(
        label: 'Restore as New Notes',
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(_RestoreMode.copies),
      ),
      lg.GlassDialogAction(
        label: 'Merge',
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
              title: 'Backup Password',
              message: 'Enter the Notes password from the backup, or the password used to lock this note.',
              placeholder: 'Password',
              confirmLabel: 'Restore',
              secure: true,
            )
          : null,
    );
    scope.sync.noteLocalChange();
    if (context.mounted) {
      showToast(context, changed == 0 ? 'Already Up to Date' : 'Backup Restored');
    }
  } on BackupRestoreCancelled {
    return;
  } on DeferredLoadException {
    if (context.mounted) showToast(context, 'Couldn’t Load Backup');
  } on FormatException catch (e) {
    if (context.mounted) await showNotice(context, title: 'Couldn’t Restore', message: e.message);
  } catch (_) {
    if (context.mounted) await showNotice(context, title: 'Couldn’t Restore Backup');
  }
}
