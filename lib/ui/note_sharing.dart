import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/strings.dart';
import '../app.dart';
import '../data/blobs/binary_resolver.dart';
import '../data/models.dart';
import '../data/note_content.dart';
import '../platform/share_file_stub.dart'
    if (dart.library.js_interop) '../platform/share_file_web.dart';
import 'editor/markdown.dart' deferred as markdown;
import 'editor/pdf_export.dart' deferred as pdf;
import 'note_actions.dart' show showToast;
import 'widgets/dialogs.dart';

enum ShareFormat { text, markdown, pdf }

/// The formats a note can be shared as, for share menus.
List<MenuAction<ShareFormat>> shareFormats(BuildContext context) => [
  MenuAction(ShareFormat.text, context.l10n.text, icon: CupertinoIcons.textformat),
  MenuAction(
    ShareFormat.markdown,
    context.l10n.markdown,
    icon: CupertinoIcons.chevron_left_slash_chevron_right,
  ),
  MenuAction(ShareFormat.pdf, context.l10n.pdf, icon: CupertinoIcons.doc_richtext),
];

/// Asks for a format, then shares [note] as that. A locked note shares only
/// while it is open ([unlocked]), because a list holds no readable content.
Future<void> shareNote(BuildContext context, Note note, {bool unlocked = false}) async {
  if (note.locked && !unlocked) {
    showToast(context, context.l10n.unlockTheNoteToShareIt);
    return;
  }
  final format = await showActionMenu<ShareFormat>(
    context,
    title: context.l10n.shareAs,
    actions: shareFormats(context),
  );
  if (format == null || !context.mounted) return;
  await shareNoteAs(context, note, format);
}

/// Exports the selected notes together as one file.
Future<bool> exportNotes(BuildContext context, List<NoteListItem> notes) async {
  final store = AppScope.of(context).store;
  final format = await showActionMenu<ShareFormat>(
    context,
    title: context.l10n.exportAs,
    actions: shareFormats(context),
  );
  if (format == null || !context.mounted) return false;

  final current = <Note>[];
  for (final note in notes) {
    final latest = await store.note(note.id);
    if (latest != null && latest.visible) current.add(latest);
  }
  if (!context.mounted || current.isEmpty) return false;
  if (current.any((note) => note.locked)) {
    showToast(context, context.l10n.unlockSelectedNotesToExport);
    return false;
  }

  final file = await buildNotesExport(
    current,
    format,
    strings: context.l10n,
    binaries: AppScope.binariesOf(context),
  );
  if (!context.mounted) return false;
  return _shareFile(context, file.name, file.mimeType, file.bytes);
}

/// Encodes a set of readable notes as one file for the system share sheet.
Future<({String name, String mimeType, Uint8List bytes})> buildNotesExport(
  List<Note> notes,
  ShareFormat format, {
  AppLocalizations? strings,
  BinaryResolver binaries = const BinaryResolver(),
}) async {
  if (notes.isEmpty || notes.any((note) => note.locked)) {
    throw ArgumentError('Export requires at least one readable note');
  }
  final documents = notes.map((note) => note.document);
  final l10n = strings ?? englishStrings;
  final name = notes.length == 1 ? fileNameFor(notes.single.title, l10n) : l10n.selectedNotes;
  final (extension, mimeType) = switch (format) {
    ShareFormat.text => ('txt', 'text/plain'),
    ShareFormat.markdown => ('md', 'text/markdown'),
    ShareFormat.pdf => ('pdf', 'application/pdf'),
  };
  final bytes = switch (format) {
    ShareFormat.text => utf8.encode(
      documents.map((doc) => readNoteText(doc).plainText).join('\n\n'),
    ),
    ShareFormat.markdown => utf8.encode(
      [for (final doc in documents) await exportNoteMarkdown(doc, binaries)].join('\n\n---\n\n'),
    ),
    ShareFormat.pdf => await _pdfBytes(_combineDocuments(documents), binaries),
  };
  return (name: '$name.$extension', mimeType: mimeType, bytes: bytes);
}

/// Loads the PDF exporter on first use; on web it is a separate download.
Future<Uint8List> _pdfBytes(Map<String, Object?> document, BinaryResolver binaries) async {
  await pdf.loadLibrary();
  return pdf.noteToPdf(document, binaries: binaries);
}

Map<String, Object?> _combineDocuments(Iterable<Map<String, Object?>> documents) => {
  'document': {
    'type': 'page',
    'children': [
      for (final (index, doc) in documents.indexed) ...[
        if (index > 0) {'type': 'divider', 'data': <String, Object?>{}},
        if (doc['document'] case {'children': final List children}) ...children,
      ],
    ],
  },
};

/// Shares [note] as [format], for a menu that already asked for it.
Future<void> shareNoteAs(BuildContext context, Note note, ShareFormat format) async {
  switch (format) {
    case ShareFormat.text:
      await _shareText(
        context,
        note,
        readNoteText(note.document).plainText,
        context.l10n.copiedAsText,
      );
    case ShareFormat.markdown:
      final binaries = AppScope.binariesOf(context);
      try {
        final text = await exportNoteMarkdown(note.document, binaries);
        if (context.mounted) {
          await _shareText(context, note, text, context.l10n.copiedAsMarkdown);
        }
      } catch (_) {
        if (context.mounted) showToast(context, context.l10n.couldntOpenThisItem);
      }
    case ShareFormat.pdf:
      await _sharePdf(context, note);
  }
}

Future<String> exportNoteMarkdown(Map<String, Object?> document, BinaryResolver binaries) async {
  await markdown.loadLibrary();
  return markdown.noteToMarkdown(document, binaries: binaries);
}

/// Opens the system share sheet; copies [text] when the platform has none.
Future<void> _shareText(BuildContext context, Note note, String text, String copiedToast) async {
  try {
    await SharePlus.instance.share(ShareParams(text: text, subject: note.title));
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showToast(context, copiedToast);
  }
}

Future<void> _sharePdf(BuildContext context, Note note) async {
  final l10n = context.l10n;
  final name = '${fileNameFor(note.title, l10n)}.pdf';
  try {
    final bytes = await _pdfBytes(note.document, AppScope.binariesOf(context));
    if (!kIsWeb) {
      await _shareNativeFile(name, 'application/pdf', bytes, subject: note.title);
    } else if (context.mounted) {
      await _shareFile(context, name, 'application/pdf', bytes, subject: note.title);
    }
  } catch (_) {
    if (context.mounted) {
      await showNotice(context, title: context.l10n.couldntMakePdf);
    }
  }
}

Future<bool> _shareFile(
  BuildContext context,
  String name,
  String mimeType,
  Uint8List bytes, {
  String? subject,
}) async {
  if (!kIsWeb) return _shareNativeFile(name, mimeType, bytes, subject: subject);
  final l10n = context.l10n;
  final share = prepareWebFileShare(name, mimeType, bytes, subject: subject);
  if (share != null) {
    final shared = webShareNeedsGesture
        ? await _shareOnNextTap(context, name, share)
        : await share();
    if (shared != null) return shared;
    if (!context.mounted) return false;
  }
  await FilePicker.saveFile(
    dialogTitle: mimeType == 'application/pdf' ? l10n.savePdf : l10n.saveFile,
    fileName: name,
    bytes: bytes,
    mimeType: mimeType,
  );
  return true;
}

Future<bool> _shareNativeFile(
  String name,
  String mimeType,
  Uint8List bytes, {
  String? subject,
}) async {
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: mimeType, name: name)],
      fileNameOverrides: [name],
      subject: subject ?? name,
    ),
  );
  return result.status != ShareResultStatus.dismissed;
}

Future<bool?> _shareOnNextTap(
  BuildContext context,
  String name,
  Future<bool?> Function() share,
) async {
  Future<bool?>? started;
  await showCupertinoDialog<void>(
    context: context,
    builder: (context) => CupertinoAlertDialog(
      title: Text(name),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () {
            started = share();
            Navigator.of(context).pop();
          },
          child: Text(context.l10n.share),
        ),
      ],
    ),
  );
  return started == null ? false : await started;
}

/// A file name from a note title: no path or reserved characters.
String fileNameFor(String title, [AppLocalizations? strings]) {
  final clean = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
  return clean.isEmpty ? (strings ?? englishStrings).note : clean;
}
