import 'dart:async' show DeferredLoadException;
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../app.dart';
import '../data/backup.dart' deferred as backup;
import 'note_actions.dart' show showToast;
import 'widgets/dialogs.dart';

/// Saves every note, folder and photo to one `.raynotes` file: a download on
/// the web, a save dialog on Android.
Future<void> exportBackup(BuildContext context) async {
  final scope = AppScope.of(context);
  final now = DateTime.now();
  try {
    await backup.loadLibrary();
    final bytes = Uint8List.fromList(utf8.encode(await backup.createBackup(scope.store, now: now)));
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Export Backup',
      fileName: backup.backupFileName(now),
      bytes: bytes,
    );
    if (!kIsWeb && path == null) return;
    await scope.store.writeMeta('backup.lastExport', now.millisecondsSinceEpoch);
    if (context.mounted) showToast(context, 'Backup Saved');
  } catch (_) {
    if (context.mounted) {
      await showNotice(context, title: 'Couldn’t Save Backup');
    }
  }
}

/// Picks a backup, asks, then merges it into the notes on this device.
Future<void> importBackup(BuildContext context) async {
  final scope = AppScope.of(context);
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
  if (!await confirmBackupMerge(context, action: 'Import')) return;
  try {
    await backup.loadLibrary();
    final changed = await backup.restoreBackup(scope.store, utf8.decode(bytes));
    scope.sync.noteLocalChange();
    if (context.mounted) {
      showToast(context, changed == 0 ? 'Already Up to Date' : 'Backup Imported');
    }
  } on DeferredLoadException {
    if (context.mounted) showToast(context, 'Couldn’t Load Backup Import');
  } on FormatException catch (e) {
    if (context.mounted) await showNotice(context, title: 'Couldn’t Import', message: e.message);
  }
}

Future<bool> confirmBackupMerge(BuildContext context, {required String action}) async {
  final result = await lg.GlassDialog.show<bool>(
    context: context,
    title: '$action Backup?',
    message: 'This keeps the newest version of each note.',
    barrierDismissible: true,
    actions: [
      lg.GlassDialogAction(
        label: 'Cancel',
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
      ),
      lg.GlassDialogAction(
        label: action,
        isPrimary: true,
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(true),
      ),
    ],
  );
  return result ?? false;
}
