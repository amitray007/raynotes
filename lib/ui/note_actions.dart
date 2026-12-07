import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/note_content.dart';
import '../data/preferences.dart';
import '../data/store.dart';
import 'editor/markdown.dart';
import 'editor/note_editor_screen.dart';
import 'widgets/dialogs.dart';
import 'widgets/glass.dart';

Future<void> openNote(BuildContext context, String noteId, {bool isNew = false}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NoteEditorScreen(noteId: noteId, isNew: isNew),
      ),
    );

Future<void> createAndOpenNote(BuildContext context, {String? folderId}) async {
  final store = AppScope.of(context).store;
  final style = await store.newNoteStyle();
  final note = await store.createNote(
    folderId: folderId ?? defaultFolderId,
    document: emptyNoteDocument(headingLevel: style.headingLevel),
  );
  if (context.mounted) await openNote(context, note.id, isNew: true);
}

Future<void> moveNoteToFolder(BuildContext context, Note note) async {
  final scope = AppScope.of(context);
  final folders = await scope.store.folders();
  if (!context.mounted) return;
  final target = await showActionMenu<String>(
    context,
    title: 'Move to Folder',
    actions: [for (final f in folders) MenuAction(f.id, f.name, checked: f.id == note.folderId)],
  );
  if (target == null || target == note.folderId) return;
  await scope.store.moveNote(note.id, target);
  scope.sync.noteLocalChange();
}

Future<void> togglePin(BuildContext context, Note note) async {
  final scope = AppScope.of(context);
  await scope.store.setPinned(note.id, !note.pinned);
  scope.sync.noteLocalChange();
}

Future<void> trashNote(BuildContext context, Note note) async {
  final scope = AppScope.of(context);
  await scope.store.trashNote(note.id);
  scope.sync.noteLocalChange();
}

Future<void> copyNoteAsMarkdown(BuildContext context, Note note) async {
  await Clipboard.setData(ClipboardData(text: noteToMarkdown(note.document)));
  if (context.mounted) showToast(context, 'Copied as Markdown');
}

/// Opens the system share sheet with the note as Markdown; copies it when
/// the platform has no share sheet.
Future<void> shareNote(BuildContext context, Note note) async {
  final text = noteToMarkdown(note.document);
  try {
    await SharePlus.instance.share(ShareParams(text: text, subject: note.title));
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showToast(context, 'Copied as Markdown');
  }
}

enum _NoteMenu { pin, share, move, markdown, delete }

/// The long-press menu for a note in a list.
Future<void> showNoteMenu(BuildContext context, Note note) async {
  final choice = await showActionMenu<_NoteMenu>(
    context,
    title: note.title.isEmpty ? 'New Note' : note.title,
    actions: [
      MenuAction(_NoteMenu.pin, note.pinned ? 'Unpin Note' : 'Pin Note'),
      const MenuAction(_NoteMenu.share, 'Share'),
      const MenuAction(_NoteMenu.move, 'Move'),
      const MenuAction(_NoteMenu.markdown, 'Copy as Markdown'),
      const MenuAction(_NoteMenu.delete, 'Delete', destructive: true),
    ],
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case _NoteMenu.pin:
      await togglePin(context, note);
    case _NoteMenu.share:
      await shareNote(context, note);
    case _NoteMenu.move:
      await moveNoteToFolder(context, note);
    case _NoteMenu.markdown:
      await copyNoteAsMarkdown(context, note);
    case _NoteMenu.delete:
      await trashNote(context, note);
  }
}

/// A short confirmation that floats above the bottom bar.
void showToast(BuildContext context, String message) {
  final overlay = Overlay.of(context);
  final colors = Theme.of(context).brightness;
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => Positioned(
      left: 0,
      right: 0,
      bottom: MediaQuery.paddingOf(context).bottom + 84,
      child: Center(
        child: GlassSurface(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Text(
            message,
            style: TextStyle(
              fontSize: 15,
              color: colors == Brightness.dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  Future.delayed(const Duration(milliseconds: 1600), entry.remove);
}
