import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show DateUtils, MaterialPageRoute;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../app.dart';
import '../data/models.dart';
import '../data/note_groups.dart';
import '../data/preferences.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'folder_editor.dart';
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

/// The page for [scope]. New Note creates in the open folder.
Route<void> notesRoute(NotesScope scope) => MaterialPageRoute<void>(
  settings: RouteSettings(
    arguments: ChromeBarSpec(folderId: scope is FolderScope ? scope.folder.id : null),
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
  bool _selectionBusy = false;
  NotesStore? _store;
  late Stream<List<Note>> _notes;
  late Stream<NoteSort> _sort;
  late Stream<SortDirection> _order;
  late Stream<Map<String, String>> _folderNames;
  static const _rowCacheLimit = 32;
  final _rows = <String, _CachedRow>{};
  (List<Note>, NoteSort, SortDirection, DateTime)? _groupInputs;
  List<NoteGroup> _grouped = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rows.clear();
    final store = AppScope.of(context).store;
    if (_store == store) return;
    _store = store;
    _sort = store.watchSort();
    _order = store.watchSortOrder();
    _folderNames = store.watchFolders().map((folders) => {for (final f in folders) f.id: f.name});
    _subscribeNotes(store);
  }

  @override
  void didUpdateWidget(NotesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != scope) {
      _collapsed.clear();
      _selected.clear();
      _selecting = false;
      _rows.clear();
      _subscribeNotes(_store!);
    }
  }

  void _subscribeNotes(NotesStore store) {
    _notes = _watch(store).map((notes) {
      if (_rows.isNotEmpty) {
        final ids = {for (final note in notes) note.id};
        _rows.removeWhere((id, _) => !ids.contains(id));
      }
      if (_selected.isNotEmpty) {
        _selected.retainAll(notes.map((note) => note.id));
      }
      return notes;
    });
  }

  NotesScope get scope => widget.scope;
  bool get _isTrash => scope is TrashScope;

  void _startSelecting() => setState(() => _selecting = true);

  void _stopSelecting() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _toggleSelected(String id) =>
      setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  Future<void> _runSelectionAction(Future<bool> Function() action) async {
    if (_selectionBusy) return;
    setState(() => _selectionBusy = true);
    try {
      if (await action() && mounted) _stopSelecting();
    } catch (_) {
      if (mounted) await showNotice(context, title: 'Couldn’t Complete Action');
    } finally {
      if (mounted) setState(() => _selectionBusy = false);
    }
  }

  Future<bool> _trashSelected(List<Note> notes) async {
    final app = AppScope.of(context);
    for (final note in notes) {
      await app.store.trashNote(note.id);
      app.sync.noteLocalChange();
    }
    return true;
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
    PinnedScope() => store.watchNotes(pinned: true),
    TagScope(:final tag) => store.watchNotes(tag: tag),
  };

  @override
  Widget build(BuildContext context) {
    final appScope = AppScope.of(context);
    return StreamBuilder<NoteSort>(
      stream: _sort,
      builder: (context, sortSnap) => StreamBuilder<SortDirection>(
        stream: _order,
        builder: (context, orderSnap) => StreamBuilder<Map<String, String>>(
          stream: _folderNames,
          builder: (context, folderSnap) => StreamBuilder<List<Note>>(
            stream: _notes,
            builder: (context, snap) {
              final notes = snap.data ?? const <Note>[];
              final sort = sortSnap.data ?? NoteSort.dateEdited;
              final order = orderSnap.data ?? SortDirection.natural;
              final folderNames = folderSnap.data ?? const <String, String>{};
              final picked = _selecting && _selected.isNotEmpty
                  ? notes.where((note) => _selected.contains(note.id)).toList()
                  : const <Note>[];
              return HideChromeBar(
                active: _selecting,
                child: NotesPage(
                  scrollCacheExtent: const ScrollCacheExtent.pixels(120),
                  title: _selecting && picked.isNotEmpty ? '${picked.length} Selected' : _title,
                  subtitle: _isTrash && notes.isEmpty ? 'No Notes' : noteCountLabel(notes.length),
                  trailing: [
                    if (_selecting)
                      GlassIconButton(
                        icon: CupertinoIcons.checkmark,
                        label: 'Done',
                        filled: true,
                        onPressed: _selectionBusy ? null : _stopSelecting,
                      )
                    else ...[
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
                      _menuButton(context, sort, order, notes),
                    ],
                  ],
                  bottomBar: _selecting
                      ? _SelectionBar(
                          enabled: picked.isNotEmpty && !_selectionBusy,
                          onMove: () =>
                              _runSelectionAction(() => moveNotesToFolder(context, picked)),
                          onExport: () => _runSelectionAction(() => exportNotes(context, picked)),
                          onLock: () => _runSelectionAction(() => lockNotes(context, picked)),
                          onDelete: () => _runSelectionAction(() => _trashSelected(picked)),
                        )
                      : null,
                  slivers: [
                    if (_isTrash) const SliverToBoxAdapter(child: _TrashExplanation()),
                    if (notes.isEmpty) ...[
                      if (snap.hasData && !_isTrash)
                        const SliverFillRemaining(hasScrollBody: false, child: _EmptyState()),
                    ] else
                      ..._groups(notes, sort, order, folderNames),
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
    List<Note> notes,
    NoteSort sort,
    SortDirection order,
    Map<String, String> folderNames,
  ) {
    final now = DateUtils.dateOnly(DateTime.now());
    final inputs = (notes, sort, order, now);
    if (inputs != _groupInputs) {
      _groupInputs = inputs;
      _grouped = groupNotes(notes, sort: sort, order: order, now: now, pinnedFirst: !_isTrash);
    }
    return [
      for (final group in _grouped)
        SliverMainAxisGroup(
          key: ValueKey(group.title),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: NotesMetrics.gutter),
              sliver: SliverToBoxAdapter(
                child: SectionHeader(
                  title: group.title,
                  collapsed: _collapsed.contains(group.title),
                  onToggle: () => setState(() {
                    if (!_collapsed.add(group.title)) _collapsed.remove(group.title);
                  }),
                ),
              ),
            ),
            if (!_collapsed.contains(group.title))
              NoteSliver(
                notes: group.notes,
                rowBuilder: (note) => _cachedRow(note, folderNames[note.folderId], now),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),
          ],
        ),
    ];
  }

  Widget _cachedRow(Note note, String? folderName, DateTime day) {
    final selected = _selecting ? _selected.contains(note.id) : null;
    final cached = _rows.remove(note.id);
    if (cached != null && cached.matches(note, folderName, day, selected)) {
      _rows[note.id] = cached;
      return cached.widget;
    }
    final widget = _isTrash
        ? _trashRow(context, note, folderName)
        : _noteRow(context, note, folderName, selected);
    if (_rows.length == _rowCacheLimit) _rows.remove(_rows.keys.first);
    _rows[note.id] = _CachedRow(note, folderName, day, selected, widget);
    return widget;
  }

  Widget _noteRow(BuildContext context, Note note, String? folderName, bool? selected) {
    final colors = NotesColors.of(context);
    return NoteRow(
      note: note,
      folderName: folderName,
      selected: selected,
      onTap: () {
        if (_selectionBusy) return;
        if (_selecting) {
          _toggleSelected(note.id);
        } else {
          openNote(context, note.id);
        }
      },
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

  Widget _trashRow(BuildContext context, Note note, String? folderName) {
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
      folderName: folderName,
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
      if (notes.isEmpty) {
        return const _SelectionButton(label: 'Edit', height: NotesMetrics.iconButton);
      }
      return ActionMenu<bool>(
        actions: const [
          MenuAction(true, 'Delete All', icon: CupertinoIcons.trash, destructive: true),
        ],
        builder: (context, open) =>
            _SelectionButton(label: 'Edit', height: NotesMetrics.iconButton, onPressed: open),
        onSelected: (_) async {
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

class _CachedRow {
  const _CachedRow(this.note, this.folderName, this.day, this.selected, this.widget);

  final Note note;
  final String? folderName;
  final DateTime day;
  final bool? selected;
  final Widget widget;

  bool matches(Note next, String? folder, DateTime date, bool? picked) =>
      folderName == folder &&
      day == date &&
      selected == picked &&
      (identical(note, next) ||
          (note.updatedAt == next.updatedAt &&
              note.editedAt == next.editedAt &&
              note.pinned == next.pinned &&
              note.title == next.title &&
              note.preview == next.preview &&
              _sameJson(note.document, next.document) &&
              _sameJson(note.lock, next.lock) &&
              note.textSize == next.textSize));
}

// The store stamps versions in milliseconds. Two writes within the same
// millisecond can still change the document or lock envelope.
bool _sameJson(Object? a, Object? b) {
  if (a == b) return true;
  if (a is Map && b is Map && a.length == b.length) {
    return a.keys.every((key) => b.containsKey(key) && _sameJson(a[key], b[key]));
  }
  if (a is List && b is List && a.length == b.length) {
    for (var i = 0; i < a.length; i++) {
      if (!_sameJson(a[i], b[i])) return false;
    }
    return true;
  }
  return false;
}

enum _BulkAction { export, lock }

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.enabled,
    required this.onMove,
    required this.onExport,
    required this.onLock,
    required this.onDelete,
  });

  final bool enabled;
  final VoidCallback onMove;
  final VoidCallback onExport;
  final VoidCallback onLock;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: NotesMetrics.barHeight,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _SelectionButton(label: 'Move', onPressed: enabled ? onMove : null),
        ),
        ActionMenu<_BulkAction>(
          alignment: lg.GlassMenuAlignment.center,
          actions: const [
            MenuAction(_BulkAction.export, 'Export', icon: NotesIcons.share),
            MenuAction(_BulkAction.lock, 'Lock', icon: CupertinoIcons.lock),
          ],
          builder: (_, open) => GlassIconButton(
            icon: NotesIcons.more,
            label: 'More',
            size: NotesMetrics.barHeight,
            onPressed: enabled ? open : null,
          ),
          onSelected: (action) {
            switch (action) {
              case _BulkAction.export:
                onExport();
              case _BulkAction.lock:
                onLock();
            }
          },
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: _SelectionButton(label: 'Delete', onPressed: enabled ? onDelete : null),
        ),
      ],
    ),
  );
}

class _SelectionButton extends StatelessWidget {
  const _SelectionButton({
    required this.label,
    this.onPressed,
    this.height = NotesMetrics.barHeight,
  });

  final String label;
  final VoidCallback? onPressed;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Semantics(
      button: true,
      enabled: onPressed != null,
      child: PressScale(
        onPressed: onPressed,
        child: SizedBox(
          height: height,
          child: GlassSurface(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: NotesText.body.copyWith(
                  color: onPressed == null ? colors.tertiaryLabel : colors.label,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrashExplanation extends StatelessWidget {
  const _TrashExplanation();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 0, NotesMetrics.gutter, 8),
    child: Text(
      'Deleted notes are removed from your device after 30 days. '
      'You can recover or permanently delete them.',
      style: NotesText.footnote.copyWith(color: NotesColors.of(context).secondaryLabel),
    ),
  );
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
