import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show DateUtils, MaterialPageRoute;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../l10n/strings.dart';
import '../app.dart';
import '../data/models.dart';
import '../data/note_groups.dart';
import '../data/preferences.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'lock_ui.dart' show recoverLockedNotes;
import 'note_actions.dart';
import 'note_sharing.dart';
import 'settings/open.dart';
import 'widgets/action_menu.dart';
import 'widgets/chrome_bar.dart';
import 'widgets/dialogs.dart';
import 'widgets/glass.dart';
import 'widgets/folder_glyph.dart';
import 'widgets/inset_group.dart';
import 'widgets/note_row.dart';
import 'widgets/notes_page.dart';
import 'widgets/route_shown.dart';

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
  const TrashScope([this.folder]);
  final Folder? folder;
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
    arguments: ChromeBarSpec(
      folderId: scope is FolderScope ? scope.folder.id : null,
      showCompose: scope is! TrashScope || scope.folder == null,
    ),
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

typedef _FolderIndex = ({Map<String, String> names, List<Folder> trash});

class _NotesScreenState extends State<NotesScreen> with RouteShownState<NotesScreen> {
  final _collapsed = <String>{};
  final _selected = <String>{};
  bool _selecting = false;
  bool _selectionBusy = false;
  bool _selectionLost = false;
  NotesStore? _store;
  late Stream<List<Note>> _notes;
  late Stream<NoteSort> _sort;
  late Stream<SortDirection> _order;
  StreamSubscription<bool>? _recoveryChanges;
  bool _hasQuarantinedNotes = false;
  late Stream<_FolderIndex> _folders;
  Map<String, int> _trashCounts = {};
  static const _rowCacheLimit = 32;
  final _rows = <String, _CachedRow>{};
  (List<Note>, NoteSort, SortDirection, DateTime, AppLocalizations)? _groupInputs;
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
    unawaited(_recoveryChanges?.cancel());
    _hasQuarantinedNotes = false;
    _recoveryChanges = store.watchQuarantinedNotes().listen((hasQuarantinedNotes) {
      if (mounted && _hasQuarantinedNotes != hasQuarantinedNotes) {
        setState(() => _hasQuarantinedNotes = hasQuarantinedNotes);
      }
    });

    _subscribeNotes(store);
  }

  @override
  void didUpdateWidget(NotesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != scope) {
      _collapsed.clear();
      _selected.clear();
      _selecting = false;
      _selectionLost = false;
      _rows.clear();
      _subscribeNotes(_store!);
    }
  }

  @override
  void dispose() {
    unawaited(_recoveryChanges?.cancel());
    super.dispose();
  }

  void _subscribeNotes(NotesStore store) {
    _folders = store.watchFolders(includeTrash: _isTrash).map((folders) {
      final names = <String, String>{};
      final trash = <Folder>[];
      for (final folder in folders) {
        names[folder.id] = folder.name;
        if (folder.inTrash && folder.trashRootId == folder.id) trash.add(folder);
      }
      return (names: names, trash: trash);
    });
    _notes = whileShown(() => _watch(store)).map((notes) {
      if (scope case TrashScope(folder: null)) {
        final standalone = <Note>[];
        _trashCounts = {};
        for (final note in notes) {
          final root = note.trashRootId;
          if (root == null) {
            standalone.add(note);
          } else {
            _trashCounts[root] = (_trashCounts[root] ?? 0) + 1;
          }
        }
        notes = standalone;
      }
      if (_rows.isNotEmpty) {
        final ids = {for (final note in notes) note.id};
        _rows.removeWhere((id, _) => !ids.contains(id));
      }
      if (_selected.isNotEmpty) {
        _selected.retainAll(notes.map((note) => note.id));
        if (_selected.isEmpty) _selectionLost = true;
      }
      return notes;
    });
  }

  NotesScope get scope => widget.scope;
  bool get _isTrash => scope is TrashScope;

  /// Rows name their folder only where notes from several folders mix, as
  /// in Notes; inside one folder the name would repeat the page title.
  bool get _showsFolder => switch (scope) {
    FolderScope() || TrashScope(folder: Folder()) => false,
    _ => true,
  };

  void _startSelecting() => setState(() {
    _selecting = true;
    _selectionLost = false;
  });

  void _stopSelecting() => setState(() {
    _selecting = false;
    _selectionLost = false;
    _selected.clear();
  });

  void _toggleSelected(String id) => setState(() {
    _selectionLost = false;
    if (!_selected.remove(id)) _selected.add(id);
  });

  Future<void> _runSelectionAction(Future<bool> Function() action) async {
    if (_selectionBusy || _selectionLost) return;
    setState(() => _selectionBusy = true);
    try {
      if (await action() && mounted) _stopSelecting();
    } catch (_) {
      if (mounted) await showNotice(context, title: context.l10n.couldntCompleteAction);
    } finally {
      if (mounted) setState(() => _selectionBusy = false);
    }
  }

  Future<bool> _trashSelected(List<Note> notes, {required bool all}) async {
    final app = AppScope.of(context);
    if (all &&
        !await confirmDestructive(
          context,
          title: context.l10n.deleteAllPrompt,
          message: context.l10n.moveNotesToTrash(notes.length),
          actionLabel: context.l10n.deleteAll,
        )) {
      return false;
    }
    for (final note in notes) {
      await app.store.trashNote(note.id);
      app.sync.noteLocalChange();
    }
    return true;
  }

  String get _title => switch (scope) {
    FolderScope(:final folder) => folder.localizedName(context.l10n),
    AllNotesScope() => context.l10n.allNotes,
    TrashScope(:final folder) => folder?.name ?? context.l10n.recentlyDeleted,
    PinnedScope() => context.l10n.pinned,
    TagScope(:final tag) => '#$tag',
  };

  String _subtitle(List<Folder> folders, int notes) {
    if (scope case TrashScope(folder: null) when folders.isNotEmpty) {
      final label = context.l10n.folderCount(folders.length);
      return notes == 0
          ? label
          : context.l10n.folderAndNoteCounts(label, context.l10n.noteCount(notes));
    }
    return _isTrash && notes == 0 ? context.l10n.noNotes : context.l10n.noteCount(notes);
  }

  Stream<List<Note>> _watch(NotesStore store) => switch (scope) {
    FolderScope(:final folder) => store.watchNotes(folderId: folder.id),
    AllNotesScope() => store.watchNotes(),
    TrashScope(:final folder) => store.watchNotes(trash: true, trashRootId: folder?.id),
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
        builder: (context, orderSnap) => StreamBuilder<_FolderIndex>(
          stream: _folders,
          builder: (context, folderSnap) => StreamBuilder<List<Note>>(
            stream: _notes,
            builder: (context, snap) {
              final notes = snap.data ?? const <Note>[];
              final sort = sortSnap.data ?? NoteSort.dateEdited;
              final order = orderSnap.data ?? SortDirection.natural;
              final trashFolders = folderSnap.data?.trash ?? const <Folder>[];
              final folderNames = folderSnap.data?.names ?? const <String, String>{};
              final picked = _selecting && _selected.isNotEmpty
                  ? notes.where((note) => _selected.contains(note.id)).toList()
                  : const <Note>[];
              final all = picked.isEmpty && !_selectionLost;
              final targets = all ? notes : picked;
              return HideChromeBar(
                active: _selecting,
                child: NotesPage(
                  titleInset: NotesMetrics.gutter,
                  titleTopSpacing: 15,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(120),
                  title: _selecting && picked.isNotEmpty
                      ? context.l10n.selectionCount(picked.length)
                      : _title,
                  subtitle: _subtitle(trashFolders, notes.length),
                  trailing: [
                    if (_selecting)
                      GlassIconButton(
                        icon: CupertinoIcons.checkmark,
                        label: context.l10n.done,
                        filled: true,
                        onPressed: _selectionBusy ? null : _stopSelecting,
                      )
                    else ...[
                      ListenableBuilder(
                        listenable: appScope.locker,
                        builder: (context, _) => appScope.locker.isUnlocked
                            ? GlassIconButton(
                                icon: CupertinoIcons.lock_open,
                                label: context.l10n.lockNow,
                                onPressed: appScope.locker.lockAll,
                              )
                            : const SizedBox.shrink(),
                      ),
                      _menuButton(context, sort, order, notes, trashFolders),
                    ],
                  ],
                  bottomBar: _selecting
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: _SelectionBar(
                            enabled: targets.isNotEmpty && !_selectionBusy,
                            all: all,
                            busy: _selectionBusy,
                            hasSelection: picked.isNotEmpty,
                            onMove: () =>
                                _runSelectionAction(() => moveNotesToFolder(context, targets)),
                            onExport: () => _runSelectionAction(() => exportNotes(context, picked)),
                            onLock: () => _runSelectionAction(() => lockNotes(context, picked)),
                            onDelete: () =>
                                _runSelectionAction(() => _trashSelected(targets, all: all)),
                          ),
                        )
                      : null,
                  slivers: [
                    if (_hasQuarantinedNotes)
                      SliverToBoxAdapter(
                        child: InsetGroup(
                          footer: context.l10n.someNotesOrEditsNeedRecoveryBeforeMessage,
                          children: [
                            ListRow(
                              title: context.l10n.recoverLockedNotes,
                              onTap: () => recoverLockedNotes(context),
                            ),
                          ],
                        ),
                      ),
                    if (scope case TrashScope(folder: null)) ...[
                      const SliverToBoxAdapter(child: _TrashExplanation()),
                      if (trashFolders.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: NotesMetrics.gutter),
                          sliver: SliverList.builder(
                            itemCount: trashFolders.length,
                            itemBuilder: (context, i) {
                              final folder = trashFolders[i];
                              const radius = Radius.circular(NotesMetrics.groupRadius);
                              return ClipRRect(
                                borderRadius: BorderRadius.vertical(
                                  top: i == 0 ? radius : Radius.zero,
                                  bottom: i == trashFolders.length - 1 ? radius : Radius.zero,
                                ),
                                child: ListRow(
                                  title: folder.name,
                                  value: context.l10n.noteCount(_trashCounts[folder.id] ?? 0),
                                  leading: FolderGlyph(appearance: folder.appearance),
                                  onTap: () =>
                                      Navigator.of(context).push(notesRoute(TrashScope(folder))),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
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
    final strings = context.l10n;
    final inputs = (notes, sort, order, now, strings);
    if (inputs != _groupInputs) {
      _groupInputs = inputs;
      _grouped = groupNotes(
        notes,
        sort: sort,
        order: order,
        now: now,
        pinnedFirst: !_isTrash,
        strings: strings,
      );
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
                folderLine: _showsFolder,
                rowBuilder: (note) => _cachedRow(
                  note,
                  !_showsFolder
                      ? null
                      : note.folderId == defaultFolderId
                      ? context.l10n.notes
                      : folderNames[note.folderId],
                  now,
                ),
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
          label: note.pinned ? context.l10n.unpin : context.l10n.pin,
          icon: note.pinned ? NotesIcons.pinSlash : NotesIcons.pin,
          color: _orange,
          onPressed: () => togglePin(context, note),
        ),
      ],
      trailingActions: [
        SwipeAction(
          label: context.l10n.share,
          icon: NotesIcons.share,
          color: _blue,
          onPressed: () => shareNote(context, note),
        ),
        SwipeAction(
          label: context.l10n.move,
          icon: NotesIcons.move,
          color: _indigo,
          onPressed: () => moveNoteToFolder(context, note),
        ),
        SwipeAction(
          label: context.l10n.delete,
          icon: NotesIcons.trash,
          color: colors.destructive,
          onPressed: () => trashNote(context, note),
        ),
      ],
    );
  }

  Widget _trashRow(BuildContext context, Note note, String? folderName) {
    if (scope case TrashScope(folder: Folder())) {
      return NoteRow(note: note, folderName: folderName, onTap: null);
    }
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
          title: context.l10n.recoverThisNoteToEditIt,
          actions: [MenuAction(true, context.l10n.recover)],
        );
        if (choice == true) await recover();
      },
      trailingActions: [
        SwipeAction(
          label: context.l10n.recover,
          icon: NotesIcons.recover,
          color: const Color(0xFF34C759),
          onPressed: recover,
        ),
        SwipeAction(
          label: context.l10n.delete,
          icon: NotesIcons.trash,
          color: colors.destructive,
          onPressed: purge,
        ),
      ],
    );
  }

  Widget _menuButton(
    BuildContext context,
    NoteSort sort,
    SortDirection order,
    List<Note> notes,
    List<Folder> trashFolders,
  ) {
    final appScope = AppScope.of(context);
    Widget trigger(BuildContext context, VoidCallback open) => GlassIconButton(
      icon: NotesIcons.more,
      label: context.l10n.more,
      showEdge: true,
      onPressed: open,
    );
    if (scope case TrashScope(folder: final folder?)) {
      return ActionMenu<bool>(
        actions: [
          MenuAction(true, context.l10n.recover, icon: NotesIcons.recover),
          MenuAction(false, context.l10n.deleteNow, icon: NotesIcons.trash, destructive: true),
        ],
        builder: trigger,
        onSelected: (recover) async {
          if (recover) {
            await appScope.store.restoreFolder(folder.id);
          } else {
            final ok = await confirmDestructive(
              context,
              title: context.l10n.deleteFolderNowPrompt,
              message: context.l10n.deleteFolderMessage(folder.name),
              actionLabel: context.l10n.deleteNow,
            );
            if (!ok) return;
            await appScope.store.purgeFolder(folder.id);
          }
          appScope.sync.noteLocalChange();
          if (context.mounted) Navigator.of(context).pop();
        },
      );
    }
    if (_isTrash) {
      if (notes.isEmpty && trashFolders.isEmpty) {
        return _SelectionButton(label: context.l10n.edit, height: NotesMetrics.iconButton);
      }
      return ActionMenu<bool>(
        actions: [
          MenuAction(true, context.l10n.deleteAll, icon: CupertinoIcons.trash, destructive: true),
        ],
        builder: (context, open) => _SelectionButton(
          label: context.l10n.edit,
          height: NotesMetrics.iconButton,
          onPressed: open,
        ),
        onSelected: (_) async {
          final ok = await confirmDestructive(
            context,
            title: context.l10n.deleteAllPrompt,
            message: context.l10n.emptyTrashMessage,
            actionLabel: context.l10n.deleteAll,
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
        MenuAction(_More.select, context.l10n.selectNotes, icon: CupertinoIcons.checkmark_circle),
        MenuAction(
          _More.sortBy,
          context.l10n.sortBy,
          icon: CupertinoIcons.arrow_up_arrow_down,
          subtitle: sort.localizedLabel(context.l10n),
          submenu: [
            for (final entry in _sortChoices.entries)
              MenuAction(
                entry.value,
                entry.key.localizedLabel(context.l10n),
                checked: sort == entry.key,
              ),
            for (final (index, entry) in _orderChoices.entries.indexed)
              MenuAction(
                entry.value,
                entry.key.localizedLabel(context.l10n, sort),
                checked: order == entry.key,
                dividerBefore: index == 0,
              ),
          ],
        ),
        MenuAction(_More.settings, context.l10n.settings, icon: NotesIcons.settings),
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
          case _More.select:
            _startSelecting();
          case _More.settings:
            unawaited(openSettings(context));
          default:
        }
      },
    );
  }
}

enum _More {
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
              note.pageBackground == next.pageBackground &&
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
    required this.all,
    required this.enabled,
    required this.busy,
    required this.hasSelection,
    required this.onMove,
    required this.onExport,
    required this.onLock,
    required this.onDelete,
  });

  final bool all;
  final bool enabled;
  final bool busy;
  final bool hasSelection;
  final VoidCallback onMove;
  final VoidCallback onExport;
  final VoidCallback onLock;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: NotesMetrics.barHeight,
    child: Row(
      spacing: 8,
      children: [
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: _SelectionButton(
              label: all ? context.l10n.moveAll : context.l10n.move,
              onPressed: enabled ? onMove : null,
            ),
          ),
        ),
        ActionMenu<_BulkAction>(
          alignment: lg.GlassMenuAlignment.center,
          actions: [
            MenuAction(
              _BulkAction.export,
              context.l10n.export,
              icon: NotesIcons.share,
              enabled: hasSelection,
            ),
            MenuAction(
              _BulkAction.lock,
              context.l10n.lock,
              icon: CupertinoIcons.lock,
              enabled: hasSelection,
            ),
          ],
          builder: (_, open) => GlassIconButton(
            icon: NotesIcons.more,
            label: context.l10n.more,
            size: NotesMetrics.barHeight,
            onPressed: busy ? null : open,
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
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: _SelectionButton(
              label: all ? context.l10n.deleteAll : context.l10n.delete,
              onPressed: enabled ? onDelete : null,
            ),
          ),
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
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: NotesText.body.copyWith(
                    color: onPressed == null ? colors.tertiaryLabel : colors.label,
                  ),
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
      context.l10n.trashRetentionHelp,
      style: NotesText.caption.copyWith(color: NotesColors.of(context).secondaryLabel),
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
          context.l10n.noNotes,
          style: NotesText.title3.copyWith(color: NotesColors.of(context).secondaryLabel),
        ),
      ),
    );
  }
}
