import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:flutter/services.dart';

import '../l10n/strings.dart';
import '../app.dart';
import '../data/models.dart';
import '../data/note_content.dart';
import '../data/preferences.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'editor/open.dart' if (dart.library.js_interop) 'editor/open_web.dart';
import 'lock_ui.dart';
import 'folder_move.dart';
import 'note_sharing.dart';
import 'widgets/dialogs.dart';
import 'widgets/glass.dart';

void prefetchNoteEditor({bool whenIdle = false}) => prefetchEditor(whenIdle: whenIdle);

Future<void> openNote(
  BuildContext context,
  String noteId, {
  bool isNew = false,
  Future<void>? created,
  bool fromSearch = false,
}) {
  final editor = buildNoteEditor(
    noteId,
    isNew: isNew,
    create: created == null ? null : () => created,
  );
  if (fromSearch) {
    return Navigator.of(context).pushReplacement(_SearchEditorRoute(builder: (_) => editor));
  }
  return _pushEditor(context, editor);
}

class _SearchEditorRoute extends MaterialPageRoute<void> {
  _SearchEditorRoute({required super.builder});

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);
}

Future<void> _pushEditor(BuildContext context, Widget editor) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => editor));

/// Opens the page for a new note at once and writes the note while the page
/// slides in, so the tap answers without waiting for the database.
Future<void> createAndOpenNote(BuildContext context, {String? folderId}) async {
  final store = AppScope.of(context).store;
  final id = store.newNoteId();
  await _pushEditor(
    context,
    buildNoteEditor(
      id,
      isNew: true,
      create: () => store.newNoteStyle().then(
        (style) => store.createNote(
          id: id,
          folderId: folderId ?? defaultFolderId,
          document: emptyNoteDocument(headingLevel: style.headingLevel),
        ),
      ),
    ),
  );
}

Future<void> moveNoteToFolder(BuildContext context, NoteListItem note) =>
    moveNotesToFolder(context, [note]);

/// Asks for a folder and moves [notes] there. Returns whether they moved.
Future<bool> moveNotesToFolder(BuildContext context, List<NoteListItem> notes) async {
  final scope = AppScope.of(context);
  if (notes.isEmpty) return false;
  final target = await chooseNoteDestination(context, notes);
  if (target == null) return false;
  await scope.store.moveNotes(
    notes.where((note) => note.folderId != target).map((note) => note.id),
    target,
  );
  scope.sync.noteLocalChange();
  return true;
}

Future<void> togglePin(BuildContext context, NoteListItem note) async {
  final scope = AppScope.of(context);
  await scope.store.setPinned(note.id, !note.pinned);
  scope.sync.noteLocalChange();
}

Future<void> trashNote(BuildContext context, NoteListItem note) async {
  final scope = AppScope.of(context);
  await scope.store.trashNote(note.id);
  scope.sync.noteLocalChange();
}

Future<void> copyNoteAsMarkdown(BuildContext context, Note note) async {
  final binaries = AppScope.binariesOf(context);
  final String markdown;
  try {
    markdown = await exportNoteMarkdown(note.document, binaries);
  } catch (_) {
    if (context.mounted) showToast(context, context.l10n.couldntOpenThisItem);
    return;
  }
  if (!context.mounted) return;
  await Clipboard.setData(ClipboardData(text: markdown));
  if (context.mounted) showToast(context, context.l10n.copiedAsMarkdown);
}

Future<void> duplicateNote(BuildContext context, NoteListItem note) async {
  final scope = AppScope.of(context);
  await scope.store.duplicateNote(note.id);
  scope.sync.noteLocalChange();
}

/// Locks a note from a list using the same password flow as bulk lock.
Future<void> lockNote(BuildContext context, NoteListItem note) async {
  try {
    await lockNotes(context, [note]);
  } catch (_) {
    if (context.mounted) await showNotice(context, title: context.l10n.couldntLockNote);
  }
}

/// Locks the selected notes, prompting for the notes password once.
Future<bool> lockNotes(BuildContext context, List<NoteListItem> notes) async {
  final scope = AppScope.of(context);
  final ids = [
    for (final note in notes)
      if (!note.locked) note.id,
  ];
  if (ids.isEmpty) return false;
  if (!await ensureNotesPassword(context) || !context.mounted) return false;

  var count = 0;
  for (final id in ids) {
    final note = await scope.store.note(id);
    if (note == null || !note.visible || note.locked) continue;
    final saved = await scope.locker.lockNote(scope.store, note, edited: false);
    if (saved == null) throw StateError('Note or password changed while locking');
    scope.sync.noteLocalChange();
    count++;
  }
  if (count == 0) return false;
  if (context.mounted) showToast(context, context.l10n.lockedNotes(count));
  return true;
}

/// Removes the lock of a note from a list, asking for the password when needed.
Future<void> unlockNote(BuildContext context, Note note) async {
  final scope = AppScope.of(context);
  final envelope = note.lock!;
  var key = await scope.locker.keyFor(envelope);
  var document = key == null ? null : await scope.locker.open(envelope, key);
  if (document == null) {
    if (!context.mounted) return;
    final password = await askNotesPassword(context);
    if (password == null || !context.mounted) return;
    key = await scope.locker.unlock(envelope, password, store: scope.store);
    document = key == null ? null : await scope.locker.open(envelope, key);
    if (document == null) {
      if (context.mounted) await showWrongPassword(context);
      return;
    }
  }
  final saved = await scope.store.removeLock(note.id, document, edited: false, expected: note);
  if (saved == null) {
    if (context.mounted) {
      await showNotice(context, title: context.l10n.noteChanged, message: context.l10n.tryAgain);
    }
    return;
  }
  scope.sync.noteLocalChange();
}

Future<void> _syncLockedCopy(BuildContext context, Note note) async {
  final scope = AppScope.of(context);
  if (!await ensureNotesPassword(context) || !context.mounted) return;
  final copy = await scope.locker.syncLockedCopy(scope.store, note);
  if (copy == null) {
    if (context.mounted) await showNotice(context, title: context.l10n.couldntCreateLockedCopy);
    return;
  }
  scope.sync.noteLocalChange();
  if (context.mounted) showToast(context, context.l10n.lockedCopyQueuedForSync);
}

Future<void> _withCurrentNote(
  BuildContext context,
  NoteListItem note,
  Future<void> Function(Note) action,
) async {
  final current = await AppScope.of(context).store.note(note.id);
  if (context.mounted && current != null && current.visible) await action(current);
}

Future<void> shareListNote(BuildContext context, NoteListItem note) =>
    _withCurrentNote(context, note, (current) => shareNote(context, current));

/// The long-press menu of a note: a row of Share, Move and Delete, then the rest.
List<Widget> noteMenuActions(BuildContext context, NoteListItem note) => [
  _IconActionRow(
    items: [
      (
        icon: NotesIcons.share,
        label: context.l10n.share,
        onTap: () => shareListNote(context, note),
      ),
      (
        icon: NotesIcons.move,
        label: context.l10n.move,
        onTap: () => moveNoteToFolder(context, note),
      ),
      (icon: NotesIcons.trash, label: context.l10n.delete, onTap: () => trashNote(context, note)),
    ],
  ),
  lg.GlassContextMenuAction(
    icon: Icon(note.pinned ? NotesIcons.pinSlash : NotesIcons.pin),
    onPressed: () => togglePin(context, note),
    child: Text(note.pinned ? context.l10n.unpinNote : context.l10n.pinNote),
  ),
  lg.GlassContextMenuAction(
    icon: Icon(note.locked ? CupertinoIcons.lock_open : CupertinoIcons.lock),
    onPressed: () => note.locked
        ? _withCurrentNote(context, note, (current) async {
            if (current.locked) await unlockNote(context, current);
          })
        : lockNote(context, note),
    child: Text(note.locked ? context.l10n.removeLock : context.l10n.lockNote),
  ),
  if (isLocalSyncCopy(note.id))
    lg.GlassContextMenuAction(
      icon: const Icon(CupertinoIcons.lock),
      onPressed: () =>
          _withCurrentNote(context, note, (current) => _syncLockedCopy(context, current)),
      child: Text(context.l10n.syncALockedCopy),
    ),
  lg.GlassContextMenuAction(
    icon: const Icon(CupertinoIcons.doc_on_doc),
    onPressed: () => duplicateNote(context, note),
    child: Text(context.l10n.duplicateNote),
  ),
];

typedef _IconAction = ({IconData icon, String label, VoidCallback onTap});

/// Icon buttons with captions side by side in a context menu. Delete shows red.
class _IconActionRow extends StatelessWidget
    implements PreferredSizeWidget, lg.GlassContextMenuActionGroup {
  const _IconActionRow({required this.items});

  final List<_IconAction> items;

  static const _tileHeight = 77.0;
  static const _separatorHeight = 8.0;

  @override
  Size get preferredSize => const Size.fromHeight(_tileHeight + _separatorHeight);

  @override
  int? indexAt(Offset position, Size size) => position.dy < _tileHeight
      ? (position.dx / size.width * items.length).floor().clamp(0, items.length - 1)
      : null;

  @override
  void select(int index) => items[index].onTap();

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final hovered = lg.GlassContextMenuActionGroup.hoveredOf(context);
    return Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: _tileHeight,
            child: Row(
              children: [
                for (final (index, item) in items.indexed)
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: item.label,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          // A slide that ends here has already run the action.
                          if (ModalRoute.of(context)?.isCurrent == false) return;
                          Navigator.of(context, rootNavigator: true).pop();
                          item.onTap();
                        },
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: index == hovered
                                ? colors.label.withValues(alpha: 0.08)
                                : const Color(0x00000000),
                            borderRadius: BorderRadius.circular(NotesMetrics.groupRadius - 8),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                item.icon,
                                size: 22,
                                color: item.icon == NotesIcons.trash
                                    ? colors.destructive
                                    : colors.label,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item.label,
                                style: NotesText.caption.copyWith(
                                  color: item.icon == NotesIcons.trash
                                      ? colors.destructive
                                      : colors.label,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          lg.GlassMenuDivider(
            height: _separatorHeight,
            color: colors.label.withValues(alpha: 0.08),
          ),
        ],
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
  Future.delayed(const Duration(milliseconds: 1600), () {
    entry
      ..remove()
      ..dispose();
  });
}
