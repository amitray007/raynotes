import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/note_groups.dart';
import '../data/preferences.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'note_actions.dart';
import 'search_screen.dart';
import 'widgets/action_menu.dart';
import 'widgets/bottom_bar.dart';
import 'widgets/dialogs.dart';
import 'widgets/glass.dart';
import 'widgets/inset_group.dart';
import 'widgets/note_row.dart';
import 'widgets/notes_page.dart';

/// Which notes a list shows.
sealed class NotesScope {
  const NotesScope();
}

class FolderScope extends NotesScope {
  const FolderScope(this.folder);
  final Folder folder;
}

class AllNotesScope extends NotesScope {
  const AllNotesScope();
}

class TrashScope extends NotesScope {
  const TrashScope();
}

class PinnedScope extends NotesScope {
  const PinnedScope();
}

class TagScope extends NotesScope {
  const TagScope(this.tag);
  final String tag;
}

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key, required this.scope});

  final NotesScope scope;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final _collapsed = <String>{};

  NotesScope get scope => widget.scope;
  bool get _isTrash => scope is TrashScope;

  String get _title => switch (scope) {
    FolderScope(:final folder) => folder.name,
    AllNotesScope() => 'All Notes',
    TrashScope() => 'Recently Deleted',
    PinnedScope() => 'Pinned',
    TagScope(:final tag) => '#$tag',
  };

  Stream<List<Note>> _watch(NotesStore store) => switch (scope) {
    FolderScope(:final folder) => store.watchNotes(folderId: folder.id),
    AllNotesScope() => store.watchNotes(),
    TrashScope() => store.watchNotes(trash: true),
    PinnedScope() => store.watchNotes().map(
      (n) => [
        for (final x in n)
          if (x.pinned) x,
      ],
    ),
    TagScope(:final tag) => store.watchNotes(tag: tag),
  };

  @override
  Widget build(BuildContext context) {
    final appScope = AppScope.of(context);
    final store = appScope.store;
    return StreamBuilder<NoteSort>(
      stream: store.watchSort(),
      builder: (context, sortSnap) => StreamBuilder<List<Folder>>(
        stream: store.watchFolders(),
        builder: (context, folderSnap) => StreamBuilder<List<Note>>(
          stream: _watch(store),
          builder: (context, snap) {
            final notes = snap.data ?? const <Note>[];
            final sort = sortSnap.data ?? NoteSort.dateEdited;
            final folderNames = {for (final f in folderSnap.data ?? const <Folder>[]) f.id: f.name};
            return NotesPage(
              title: _title,
              subtitle: noteCountLabel(notes.length),
              trailing: [
                // Lock Now shows while locked notes are open, as in Notes.
                ListenableBuilder(
                  listenable: appScope.locker,
                  builder: (context, _) => appScope.locker.isUnlocked
                      ? GlassIconButton(
                          icon: CupertinoIcons.lock_open,
                          label: 'Lock Now',
                          onPressed: appScope.locker.lockAll,
                        )
                      : const SizedBox.shrink(),
                ),
                _menuButton(context, sort, notes),
              ],
              bottomBar: _isTrash
                  ? null
                  : SearchComposeBar(
                      onSearch: () => openSearch(context),
                      onCompose: () => createAndOpenNote(
                        context,
                        folderId: scope is FolderScope ? (scope as FolderScope).folder.id : null,
                      ),
                    ),
              slivers: [
                if (!snap.hasData)
                  const SliverToBoxAdapter(child: SizedBox.shrink())
                else if (notes.isEmpty)
                  const SliverFillRemaining(hasScrollBody: false, child: _EmptyState())
                else
                  ..._groups(context, notes, sort, folderNames),
                if (_isTrash && notes.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 36),
                      child: Text(
                        'Notes are available here for 30 days. After that time, notes will be permanently deleted.',
                        textAlign: TextAlign.center,
                        style: NotesText.footnote.copyWith(
                          color: NotesColors.of(context).secondaryLabel,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _groups(
    BuildContext context,
    List<Note> notes,
    NoteSort sort,
    Map<String, String> folderNames,
  ) {
    final groups = groupNotes(notes, sort: sort, now: DateTime.now(), pinnedFirst: !_isTrash);
    final showFolder = scope is! FolderScope;
    return [
      for (final group in groups)
        SliverToBoxAdapter(
          child: InsetGroup(
            separatorIndent: 20,
            header: SectionHeader(
              title: group.title,
              collapsed: _collapsed.contains(group.title),
              onToggle: () => setState(() {
                _collapsed.contains(group.title)
                    ? _collapsed.remove(group.title)
                    : _collapsed.add(group.title);
              }),
            ),
            children: _collapsed.contains(group.title)
                ? const []
                : [
                    for (final note in group.notes)
                      _isTrash
                          ? _trashRow(context, note, folderNames)
                          : _noteRow(context, note, showFolder ? folderNames[note.folderId] : null),
                  ],
          ),
        ),
    ];
  }

  Widget _noteRow(BuildContext context, Note note, String? folderName) {
    final colors = NotesColors.of(context);
    return NoteRow(
      note: note,
      folderName: folderName,
      onTap: () => openNote(context, note.id),
      onLongPress: () => showNoteMenu(context, note),
      leadingActions: [
        SwipeAction(
          label: note.pinned ? 'Unpin' : 'Pin',
          icon: note.pinned ? NotesIcons.pinSlash : NotesIcons.pin,
          color: const Color(0xFFFF9F0A),
          onPressed: () => togglePin(context, note),
        ),
      ],
      trailingActions: [
        SwipeAction(
          label: 'Move',
          icon: NotesIcons.move,
          color: const Color(0xFF5E5CE6),
          onPressed: () => moveNoteToFolder(context, note),
        ),
        SwipeAction(
          label: 'Delete',
          icon: NotesIcons.trash,
          color: colors.destructive,
          onPressed: () => trashNote(context, note),
        ),
      ],
    );
  }

  Widget _trashRow(BuildContext context, Note note, Map<String, String> folderNames) {
    final scopeData = AppScope.of(context);
    final colors = NotesColors.of(context);
    Future<void> recover() async {
      await scopeData.store.restoreNote(note.id);
      scopeData.sync.noteLocalChange();
    }

    Future<void> purge() async {
      await scopeData.store.purgeNote(note.id);
      scopeData.sync.noteLocalChange();
    }

    return NoteRow(
      note: note,
      folderName: folderNames[note.folderId],
      onTap: () async {
        final choice = await showActionMenu<bool>(
          context,
          title: 'Recently deleted notes can’t be edited. To edit this note, recover it.',
          actions: const [MenuAction(true, 'Recover')],
        );
        if (choice == true) await recover();
      },
      trailingActions: [
        SwipeAction(
          label: 'Recover',
          icon: NotesIcons.recover,
          color: const Color(0xFF34C759),
          onPressed: recover,
        ),
        SwipeAction(
          label: 'Delete',
          icon: NotesIcons.trash,
          color: colors.destructive,
          onPressed: purge,
        ),
      ],
    );
  }

  Widget _menuButton(BuildContext context, NoteSort sort, List<Note> notes) {
    final appScope = AppScope.of(context);
    Widget trigger(BuildContext context, VoidCallback open) =>
        GlassIconButton(icon: NotesIcons.more, label: 'More', onPressed: open);
    if (_isTrash) {
      return ActionMenu<bool>(
        actions: const [
          MenuAction(true, 'Delete All', icon: CupertinoIcons.trash, destructive: true),
        ],
        builder: trigger,
        onSelected: (_) async {
          if (notes.isEmpty) return;
          final ok = await confirmDestructive(
            context,
            title: 'Delete All?',
            message: 'These notes will be deleted. This action can’t be undone.',
            actionLabel: 'Delete All',
          );
          if (ok) {
            await appScope.store.emptyTrash();
            appScope.sync.noteLocalChange();
          }
        },
      );
    }
    return ActionMenu<NoteSort>(
      actions: [
        MenuAction(
          sort,
          'Sort By',
          icon: CupertinoIcons.arrow_up_arrow_down,
          submenu: [
            MenuAction(NoteSort.dateEdited, 'Date Edited', checked: sort == NoteSort.dateEdited),
            MenuAction(NoteSort.dateCreated, 'Date Created', checked: sort == NoteSort.dateCreated),
            MenuAction(NoteSort.title, 'Title', checked: sort == NoteSort.title),
          ],
        ),
      ],
      builder: trigger,
      onSelected: appScope.store.setSort,
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 160),
      child: Center(
        child: Text(
          'No Notes',
          style: NotesText.title3.copyWith(color: NotesColors.of(context).secondaryLabel),
        ),
      ),
    );
  }
}
