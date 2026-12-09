import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';

import '../l10n/strings.dart';
import '../app.dart';
import '../data/blobs/blob_store.dart';
import '../data/store.dart';
import 'editor/markdown_import.dart' deferred as markdown;
import 'note_actions.dart' show showToast;
import 'widgets/dialogs.dart';

/// Picks Markdown or text files and makes one note of each in [folderId]
/// (the default folder when null).
Future<void> importMarkdownFiles(BuildContext context, {String? folderId}) async {
  final scope = AppScope.of(context);
  final List<Uint8List> files;
  try {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['md', 'markdown', 'txt'],
    );
    files = await Future.wait(picked.map((file) => file.readAsBytes()));
  } catch (_) {
    if (context.mounted) {
      await showNotice(context, title: context.l10n.couldntOpenFilePicker);
    }
    return;
  }
  if (files.isEmpty) return;
  try {
    await markdown.loadLibrary();
  } catch (_) {
    if (context.mounted) showToast(context, context.l10n.couldntLoadMarkdownImport);
    return;
  }
  var imported = 0;
  var oversized = false;
  for (final bytes in files) {
    final text = utf8.decode(bytes, allowMalformed: true);
    try {
      await scope.store.createNote(
        folderId: folderId ?? defaultFolderId,
        document: await markdown.markdownToNote(text, binaries: scope.binaries),
      );
      imported++;
    } on BlobTooLarge {
      oversized = true;
    }
  }
  if (imported > 0) scope.sync.noteLocalChange();
  if (!context.mounted) return;
  showToast(
    context,
    oversized ? context.l10n.photoIsTooLarge : context.l10n.importedNotes(imported),
  );
}
