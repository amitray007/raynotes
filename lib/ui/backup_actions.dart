import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../app.dart';
import '../data/backup.dart';
import 'note_actions.dart' show showToast;
import 'widgets/dialogs.dart';

/// Saves every note, folder and photo to one `.raynotes` file: a download on
/// the web, a save dialog on Android.
Future<void> exportBackup(BuildContext context) async {
  final scope = AppScope.of(context);
  final now = DateTime.now();
  final bytes = Uint8List.fromList(utf8.encode(await createBackup(scope.store, now: now)));
  try {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Export Backup',
      fileName: backupFileName(now),
      bytes: bytes,
    );
    if (context.mounted && (kIsWeb || path != null)) showToast(context, 'Backup Saved');
  } catch (_) {
    if (context.mounted) {
      await showNotice(context, title: 'Couldn’t Save', message: 'The backup could not be saved.');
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
      await showNotice(context, title: 'Couldn’t Open', message: 'The file picker did not open.');
    }
    return;
  }
  final bytes = picked?.files.firstOrNull?.bytes;
  if (bytes == null || !context.mounted) return;
  if (!await _confirmImport(context)) return;
  try {
    final changed = await restoreBackup(scope.store, utf8.decode(bytes));
    scope.sync.noteLocalChange();
    if (context.mounted) {
      showToast(context, changed == 0 ? 'Already Up to Date' : 'Backup Imported');
    }
  } on FormatException catch (e) {
    if (context.mounted) await showNotice(context, title: 'Couldn’t Import', message: e.message);
  }
}

Future<bool> _confirmImport(BuildContext context) async {
  final result = await lg.GlassDialog.show<bool>(
    context: context,
    title: 'Import Backup?',
    message: 'Notes in this backup are added to this device. When a note exists in both, the newer version is kept.',
    barrierDismissible: true,
    actions: [
      lg.GlassDialogAction(
        label: 'Cancel',
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
      ),
      lg.GlassDialogAction(
        label: 'Import',
        isPrimary: true,
        onPressed: () => Navigator.of(context, rootNavigator: true).pop(true),
      ),
    ],
  );
  return result ?? false;
}
