import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/note_content.dart';
import '../data/preferences.dart';
import '../data/store.dart';
import 'editor/markdown.dart';
import 'editor/note_editor_screen.dart';
import '../theme/tokens.dart';
import 'lock_ui.dart';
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

Future<void> moveNoteToFolder(BuildContext context, Note note) =>
    moveNotesToFolder(context, [note]);

/// Asks for a folder and moves [notes] there. Returns whether they moved.
Future<bool> moveNotesToFolder(BuildContext context, List<Note> notes) async {
  final scope = AppScope.of(context);
  final folders = await scope.store.folders();
  if (!context.mounted) return false;
  final target = await showActionMenu<String>(
    context,
    title: 'Move to Folder',
    actions: [
      for (final f in folders)
        MenuAction(f.id, f.name, checked: notes.every((n) => n.folderId == f.id)),
    ],
  );
  if (target == null) return false;
  for (final note in notes.where((n) => n.folderId != target)) {
    await scope.store.moveNote(note.id, target);
  }
  scope.sync.noteLocalChange();
  return true;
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

Future<void> duplicateNote(BuildContext context, Note note) async {
  final scope = AppScope.of(context);
  await scope.store.duplicateNote(note.id);
  scope.sync.noteLocalChange();
}

/// Locks a note from a list: asks for the notes password when the session has none.
Future<void> lockNote(BuildContext context, Note note) async {
  final scope = AppScope.of(context);
  if (!await ensureNotesPassword(context)) return;
  final key = await scope.locker.newKey();
  final envelope = await scope.locker.seal(note.document, key);
  await scope.store.saveLocked(note.id, envelope, note.title, edited: false);
  scope.sync.noteLocalChange();
  if (context.mounted) showToast(context, 'Note Locked');
}

/// Removes the lock of a note from a list, asking for the password when needed.
Future<void> unlockNote(BuildContext context, Note note) async {
  final scope = AppScope.of(context);
  var key = await scope.locker.keyFor(note.lock!);
  if (key == null) {
    if (!context.mounted) return;
    final password = await askNotesPassword(context);
    if (password == null) return;
    key = await scope.locker.unlock(note.lock!, password);
    if (key == null) {
      if (context.mounted) await showWrongPassword(context);
      return;
    }
  }
  final document = await scope.locker.open(note.lock!, key);
  if (document == null) return;
  await scope.store.removeLock(note.id, document, edited: false);
  scope.sync.noteLocalChange();
}

/// The long-press menu of a note: a row of Share, Move and Delete, then the rest.
List<Widget> noteMenuActions(BuildContext context, Note note) => [
  _IconActionRow(
    items: [
      (icon: NotesIcons.share, label: 'Share', onTap: () => shareNote(context, note)),
      (icon: NotesIcons.move, label: 'Move', onTap: () => moveNoteToFolder(context, note)),
      (icon: NotesIcons.trash, label: 'Delete', onTap: () => trashNote(context, note)),
    ],
  ),
  lg.GlassContextMenuAction(
    icon: Icon(note.pinned ? NotesIcons.pinSlash : NotesIcons.pin),
    onPressed: () => togglePin(context, note),
    child: Text(note.pinned ? 'Unpin Note' : 'Pin Note'),
  ),
  lg.GlassContextMenuAction(
    icon: Icon(note.locked ? CupertinoIcons.lock_open : CupertinoIcons.lock),
    onPressed: () => note.locked ? unlockNote(context, note) : lockNote(context, note),
    child: Text(note.locked ? 'Remove Lock' : 'Lock Note'),
  ),
  lg.GlassContextMenuAction(
    icon: const Icon(CupertinoIcons.doc_on_doc),
    onPressed: () => duplicateNote(context, note),
    child: const Text('Duplicate Note'),
  ),
];

typedef _IconAction = ({IconData icon, String label, VoidCallback onTap});

/// Icon buttons with captions side by side in a context menu. Delete shows red.
class _IconActionRow extends StatelessWidget {
  const _IconActionRow({required this.items});

  final List<_IconAction> items;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            for (final item in items)
              Expanded(
                child: Semantics(
                  button: true,
                  label: item.label,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      Navigator.of(context, rootNavigator: true).pop();
                      item.onTap();
                    },
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          item.icon,
                          size: 22,
                          color: item.label == 'Delete' ? colors.destructive : colors.label,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.label,
                          style: NotesText.caption.copyWith(
                            color: item.label == 'Delete' ? colors.destructive : colors.label,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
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
