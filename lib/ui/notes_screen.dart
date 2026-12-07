import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show MaterialPageRoute;

import '../app.dart';
import '../data/models.dart';
import '../data/note_groups.dart';
import '../data/preferences.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'folder_editor.dart';
import 'import_markdown.dart';
import 'note_actions.dart';
import 'note_sharing.dart';
import 'settings_screen.dart';
import 'widgets/action_menu.dart';
import 'widgets/chrome_bar.dart';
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

/// The page for [scope]. Lists other than Recently Deleted carry the fixed
/// bottom bar, and New Note from it creates in the open folder.
Route<void> notesRoute(NotesScope scope) => MaterialPageRoute<void>(
  settings: RouteSettings(
    arguments: scope is TrashScope
        ? null
        : ChromeBarSpec(folderId: scope is FolderScope ? scope.folder.id : null),
  ),
  builder: (_) => NotesScreen(scope: scope),
);

const _orange = Color(0xFFFF9F0A);
const _indigo = Color(0xFF5E5CE6);
const _blue = Color(0xFF0A84FF);

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key, required this.scope});

  final NotesScope scope;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final _collapsed = <String>{};
  final _selected = <String>{};
  bool _selecting = false;

  NotesScope get scope => widget.scope;
  bool get _isTrash => scope is TrashScope;

  void _startSelecting() => setState(() => _selecting = true);

  void _stopSelecting() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _toggleSelected(String id) =>
      setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  List<Note> _selectedNotes(List<Note> notes) => [
    for (final n in notes)
      if (_selected.contains(n.id)) n,
  ];

  Future<void> _moveSelected(List<Note> notes) async {
    if (await moveNotesToFolder(context, _selectedNotes(notes))) _stopSelecting();
  }

  Future<void> _trashSelected(List<Note> notes) async {
    final scopeData = AppScope.of(context);
    for (final note in _selectedNotes(notes)) {
      await scopeData.store.trashNote(note.id);
    }
    scopeData.sync.noteLocalChange();
    _stopSelecting();
  }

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
      builder: (context, sortSnap) => StreamBuilder<SortDirection>(
        stream: store.watchSortOrder(),
        builder: (context, orderSnap) => StreamBuilder<List<Folder>>(
          stream: store.watchFolders(),
          builder: (context, folderSnap) => StreamBuilder<List<Note>>(
            stream: _watch(store),
            builder: (context, snap) {
              final notes = snap.data ?? const <Note>[];
              final sort = sortSnap.data ?? NoteSort.dateEdited;
              final order = orderSnap.data ?? SortDirection.natural;
              final folderNames = {
                for (final f in folderSnap.data ?? const <Folder>[]) f.id: f.name,
              };
              return HideChromeBar(
                active: _selecting,
                child: NotesPage(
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
                    if (_selecting)
                      GlassTextButton(label: 'Done', onPressed: _stopSelecting)
                    else
                      _menuButton(context, sort, order, notes),
                  ],
                  bottomBar: _isTrash
                      ? null
                      : _selecting
                      ? _SelectionBar(
                          count: _selected.length,
                          onMove: () => _moveSelected(notes),
                          onDelete: () => _trashSelected(notes),
                        )
                      : null,
                  slivers: [
                    if (!snap.hasData)
                      const SliverToBoxAdapter(child: SizedBox.shrink())
                    else if (notes.isEmpty)
                      const SliverFillRemaining(hasScrollBody: false, child: _EmptyState())
                    else
                      ..._groups(context, notes, sort, order, folderNames),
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
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _groups(
    BuildContext context,
    List<Note> notes,
    NoteSort sort,
    SortDirection order,
    Map<String, String> folderNames,
  ) {
    final groups = groupNotes(
      notes,
      sort: sort,
      order: order,
      now: DateTime.now(),
      pinnedFirst: !_isTrash,
    );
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
                          : _noteRow(context, note, folderNames[note.folderId]),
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
      selected: _selecting ? _selected.contains(note.id) : null,
      onTap: () => _selecting ? _toggleSelected(note.id) : openNote(context, note.id),
      menuActions: noteMenuActions(context, note),
      leadingActions: [
        SwipeAction(
          label: note.pinned ? 'Unpin' : 'Pin',
          icon: note.pinned ? NotesIcons.pinSlash : NotesIcons.pin,
          color: _orange,
          onPressed: () => togglePin(context, note),
        ),
      ],
      trailingActions: [
        SwipeAction(
          label: 'Share',
          icon: NotesIcons.share,
          color: _blue,
          onPressed: () => shareNote(context, note),
        ),
        SwipeAction(
          label: 'Move',
          icon: NotesIcons.move,
          color: _indigo,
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
          title: 'Recover this note to edit it.',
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

  Widget _menuButton(BuildContext context, NoteSort sort, SortDirection order, List<Note> notes) {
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
            message: 'This permanently deletes these notes.',
            actionLabel: 'Delete All',
          );
          if (ok) {
            await appScope.store.emptyTrash();
            appScope.sync.noteLocalChange();
          }
        },
      );
    }
    return ActionMenu<_More>(
      actions: [
        if (scope is FolderScope)
          const MenuAction(_More.addFolder, 'Add Folder', icon: NotesIcons.newFolder),
        const MenuAction(_More.select, 'Select Notes', icon: CupertinoIcons.checkmark_circle),
        MenuAction(
          _More.sortBy,
          'Sort By',
          icon: CupertinoIcons.arrow_up_arrow_down,
          subtitle: _sortLabels[sort],
          submenu: [
            for (final entry in _sortChoices.entries)
              MenuAction(entry.value, _sortLabels[entry.key]!, checked: sort == entry.key),
            for (final (index, entry) in _orderChoices.entries.indexed)
              MenuAction(
                entry.value,
                entry.key.label(sort),
                checked: order == entry.key,
                dividerBefore: index == 0,
              ),
          ],
        ),
        const MenuAction(
          _More.importMarkdown,
          'Import Markdown…',
          icon: CupertinoIcons.arrow_down_doc,
        ),
        const MenuAction(_More.settings, 'Settings', icon: NotesIcons.settings),
      ],
      builder: trigger,
      onSelected: (choice) {
        final newSort = _sortChoices.entries.where((e) => e.value == choice).firstOrNull?.key;
        if (newSort != null) {
          appScope.store.setSort(newSort);
          return;
        }
        final newOrder = _orderChoices.entries.where((e) => e.value == choice).firstOrNull?.key;
        if (newOrder != null) {
          appScope.store.setSortOrder(newOrder);
          return;
        }
        switch (choice) {
          case _More.addFolder:
            if (scope case FolderScope(:final folder)) {
              openFolderEditor(context, parentId: folder.id);
            }
          case _More.select:
            _startSelecting();
          case _More.importMarkdown:
            importMarkdownFiles(
              context,
              folderId: switch (scope) {
                FolderScope(:final folder) => folder.id,
                _ => null,
              },
            );
          case _More.settings:
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
          default:
        }
      },
    );
  }
}

enum _More {
  addFolder,
  select,
  sortBy,
  importMarkdown,
  settings,
  sortEdited,
  sortCreated,
  sortTitle,
  orderNatural,
  orderReversed,
}

const _sortChoices = {
  NoteSort.dateEdited: _More.sortEdited,
  NoteSort.dateCreated: _More.sortCreated,
  NoteSort.title: _More.sortTitle,
};

const _orderChoices = {
  SortDirection.natural: _More.orderNatural,
  SortDirection.reversed: _More.orderReversed,
};

const _sortLabels = {
  NoteSort.dateEdited: 'Date Edited',
  NoteSort.dateCreated: 'Date Created',
  NoteSort.title: 'Title',
};

/// The glass bar of Select Notes: Move, the count, Delete.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.count, required this.onMove, required this.onDelete});

  final int count;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final enabled = count > 0;
    return SizedBox(
      height: NotesMetrics.barHeight,
      child: GlassSurface(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            _BarAction(label: 'Move', icon: NotesIcons.move, onPressed: enabled ? onMove : null),
            Expanded(
              child: Center(
                child: Text(
                  count == 0 ? 'Select Notes' : '$count Selected',
                  style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                ),
              ),
            ),
            _BarAction(
              label: 'Delete',
              icon: NotesIcons.trash,
              onPressed: enabled ? onDelete : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _BarAction extends StatelessWidget {
  const _BarAction({required this.label, required this.icon, required this.onPressed});

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final color = onPressed == null ? colors.tertiaryLabel : colors.label;
    return Semantics(
      button: true,
      label: label,
      child: PressScale(
        onPressed: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: color),
              Text(label, style: NotesText.caption.copyWith(color: color)),
            ],
          ),
        ),
      ),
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
