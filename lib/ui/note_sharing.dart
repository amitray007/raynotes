import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../data/models.dart';
import '../data/note_content.dart';
import 'editor/markdown.dart';
import 'editor/pdf_export.dart' deferred as pdf;
import 'note_actions.dart' show showToast;
import 'widgets/dialogs.dart';

enum ShareFormat { text, markdown, pdf }

/// The formats a note can be shared as, for share menus.
const shareFormats = [
  MenuAction(ShareFormat.text, 'Text', icon: CupertinoIcons.textformat),
  MenuAction(
    ShareFormat.markdown,
    'Markdown',
    icon: CupertinoIcons.chevron_left_slash_chevron_right,
  ),
  MenuAction(ShareFormat.pdf, 'PDF', icon: CupertinoIcons.doc_richtext),
];

/// Asks for a format, then shares [note] as that. A locked note shares only
/// while it is open ([unlocked]), because a list holds no readable content.
Future<void> shareNote(BuildContext context, Note note, {bool unlocked = false}) async {
  if (note.locked && !unlocked) {
    showToast(context, 'Unlock the Note to Share It');
    return;
  }
  final format = await showActionMenu<ShareFormat>(
    context,
    title: 'Share As',
    actions: shareFormats,
  );
  if (format == null || !context.mounted) return;
  await shareNoteAs(context, note, format);
}

/// Shares [note] as [format], for a menu that already asked for it.
Future<void> shareNoteAs(BuildContext context, Note note, ShareFormat format) async {
  switch (format) {
    case ShareFormat.text:
      await _shareText(context, note, readNoteText(note.document).plainText, 'Copied as Text');
    case ShareFormat.markdown:
      await _shareText(context, note, noteToMarkdown(note.document), 'Copied as Markdown');
    case ShareFormat.pdf:
      await _sharePdf(context, note);
  }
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

/// Shares the PDF through the share sheet on Android; the web downloads it.
Future<void> _sharePdf(BuildContext context, Note note) async {
  final name = '${fileNameFor(note.title)}.pdf';
  try {
    await pdf.loadLibrary();
    final bytes = await pdf.noteToPdf(note.document);
    if (kIsWeb) {
      await FilePicker.platform.saveFile(dialogTitle: 'Save PDF', fileName: name, bytes: bytes);
    } else {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'application/pdf', name: name)],
          fileNameOverrides: [name],
          subject: note.title,
        ),
      );
    }
  } catch (_) {
    if (context.mounted) {
      await showNotice(context, title: 'Couldn’t Make PDF');
    }
  }
}

/// A file name from a note title: no path or reserved characters.
String fileNameFor(String title) {
  final clean = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
  return clean.isEmpty ? 'Note' : clean;
}
