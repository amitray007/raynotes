import 'package:flutter/cupertino.dart';

import '../l10n/strings.dart';
import '../app.dart';
import '../data/backup.dart';
import '../data/blobs/binary_resolver.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'note_actions.dart' show openNote, showToast;
import 'widgets/action_menu.dart';
import 'widgets/dialogs.dart';
import 'widgets/glass.dart';
import 'widgets/inset_group.dart';
import 'widgets/notes_page.dart';

export '../l10n/strings.dart' show formatBytes;

enum _StorageSort {
  size,
  date,
  title;

  String label(AppLocalizations strings) => switch (this) {
    size => strings.size,
    date => strings.dateEdited,
    title => strings.title,
  };
}

/// Counts and sizes of what Raynotes keeps on this device.
class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key});

  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  StorageUsage? _usage;
  NotesStore? _store;
  late BinaryResolver _binaries;
  var _sort = _StorageSort.size;
  List<NoteStorage> _ordered = const [];
  var _selecting = false;
  var _deleting = false;
  final _selected = <String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    if (_store == scope.store && _binaries == scope.binaries) return;
    _store = scope.store;
    _binaries = scope.binaries;
    _measure();
  }

  Future<void> _measure() async {
    final store = _store!;
    final binaries = _binaries;
    final usage = await measureStorage(store, binaries: binaries);
    if (!mounted || store != _store || binaries != _binaries) return;
    setState(() {
      _usage = usage;
      _reorder();
      if (_selected.isNotEmpty) {
        _selected.retainAll(usage.noteSizes.where((note) => !note.inTrash).map((note) => note.id));
      }
    });
  }

  Future<void> _empty() async {
    final scope = AppScope.of(context);
    final ok = await confirmDestructive(
      context,
      title: context.l10n.emptyRecentlyDeletedPrompt,
      message: context.l10n.emptyTrashMessage,
      actionLabel: context.l10n.empty,
    );
    if (!ok) return;
    await scope.store.emptyTrash();
    scope.sync.noteLocalChange();
    await _measure();
    if (mounted) showToast(context, context.l10n.recentlyDeletedEmptied);
  }

  void _finishSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _select(String id) => setState(() {
    if (!_selected.remove(id)) _selected.add(id);
  });

  Future<void> _trashSelected() async {
    final scope = AppScope.of(context);
    final ids = Set<String>.of(_selected);
    final ok = await confirmDestructive(
      context,
      title: context.l10n.moveNotesToTrash(ids.length),
      message: context.l10n.youCanRecoverTheseNotesFor30Days,
      actionLabel: context.l10n.move,
    );
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    try {
      await scope.store.trashSelectedNotes(ids);
      scope.sync.noteLocalChange();
      if (!mounted) return;
      _finishSelection();
      await _measure();
    } catch (_) {
      if (mounted) await showNotice(context, title: context.l10n.couldntMoveNotes);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _reorder() {
    _ordered = [...?_usage?.noteSizes]
      ..sort((a, b) {
        final order = switch (_sort) {
          _StorageSort.size => b.bytes.compareTo(a.bytes),
          _StorageSort.date => b.editedAt.compareTo(a.editedAt),
          _StorageSort.title => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        };
        return order == 0 ? a.id.compareTo(b.id) : order;
      });
  }

  Widget _storageMenu(bool canSelect) => ActionMenu<String>(
    itemInset: 0,
    actions: [
      if (canSelect)
        MenuAction('select', context.l10n.selectNotes, icon: CupertinoIcons.checkmark_circle),
      MenuAction(
        'sort',
        context.l10n.sortBy,
        icon: CupertinoIcons.sort_down,
        submenu: [
          for (final sort in _StorageSort.values)
            MenuAction(sort.name, sort.label(context.l10n), checked: _sort == sort),
        ],
      ),
    ],
    onSelected: (option) => setState(() {
      if (option == 'select') {
        _selecting = true;
      } else {
        _sort = _StorageSort.values.byName(option);
        _reorder();
      }
    }),
    builder: (_, open) =>
        GlassIconButton(icon: NotesIcons.more, label: context.l10n.more, onPressed: open),
  );

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final usage = _usage;
    final notes = _ordered;
    return NotesPage(
      title: context.l10n.storage,
      subtitle: _selecting ? context.l10n.selectionCount(_selected.length) : null,
      trailing: [
        if (_selecting)
          GlassTextButton(label: context.l10n.done, onPressed: _finishSelection)
        else if (notes.isNotEmpty)
          _storageMenu(notes.any((note) => !note.inTrash)),
      ],
      bottomBar: _selecting && _selected.isNotEmpty
          ? Align(
              alignment: Alignment.centerRight,
              child: GlassIconButton(
                icon: NotesIcons.trash,
                label: context.l10n.moveSelectedToRecentlyDeleted,
                onPressed: _deleting ? null : _trashSelected,
              ),
            )
          : null,
      slivers: [
        SliverToBoxAdapter(
          child: InsetGroup(
            children: [
              if (usage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        formatBytes(usage.noteBytes + usage.photoBytes, context.l10n),
                        style: NotesText.title1,
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(
                          height: 18,
                          child: usage.noteBytes + usage.photoBytes == 0
                              ? ColoredBox(color: colors.fill, child: const SizedBox.expand())
                              : Row(
                                  children: [
                                    if (usage.noteBytes > 0)
                                      Expanded(
                                        flex: usage.noteBytes,
                                        child: const ColoredBox(
                                          color: Color(0xffedaf28),
                                          child: SizedBox.expand(),
                                        ),
                                      ),
                                    if (usage.photoBytes > 0)
                                      Expanded(
                                        flex: usage.photoBytes,
                                        child: const ColoredBox(
                                          color: Color(0xffad71d8),
                                          child: SizedBox.expand(),
                                        ),
                                      ),
                                  ],
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 16,
                        runSpacing: 6,
                        children: [
                          _CategoryLabel(
                            context.l10n.notes,
                            usage.noteBytes,
                            const Color(0xffedaf28),
                          ),
                          if (usage.photoBytes > 0)
                            _CategoryLabel(
                              context.l10n.photos,
                              usage.photoBytes,
                              const Color(0xffad71d8),
                            ),
                        ],
                      ),
                    ],
                  ),
                )
              else
                const Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator()),
            ],
          ),
        ),
        if (notes.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(child: SettingsSectionLabel(context.l10n.notes)),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            sliver: SliverList.builder(
              itemCount: notes.length,
              itemBuilder: (_, i) {
                final note = notes[i];
                final selectable = _selecting && !note.inTrash;
                final selected = _selected.contains(note.id);
                return ClipRRect(
                  borderRadius: BorderRadius.vertical(
                    top: i == 0 ? const Radius.circular(24) : Radius.zero,
                    bottom: i == notes.length - 1 ? const Radius.circular(24) : Radius.zero,
                  ),
                  child: Semantics(
                    selected: selectable ? selected : null,
                    child: ListRow(
                      title: note.title.isEmpty ? context.l10n.newNote : note.title,
                      subtitle: note.inTrash ? context.l10n.recentlyDeleted : null,
                      value: formatBytes(note.bytes, context.l10n),
                      icon: !selectable
                          ? null
                          : selected
                          ? CupertinoIcons.checkmark_circle_fill
                          : CupertinoIcons.circle,
                      chevron: !_selecting && !note.inTrash,
                      onTap: note.inTrash
                          ? null
                          : selectable
                          ? () => _select(note.id)
                          : () async {
                              await openNote(context, note.id);
                              if (mounted) await _measure();
                            },
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        SliverToBoxAdapter(
          child: InsetGroup(
            separatorIndent: 16,
            footer: (usage?.deleted ?? 0) > 0
                ? context.l10n.deletedFoldersAndNotesAreKeptForMessage
                : null,
            children: [
              ListRow(
                title: context.l10n.notes,
                value: context.decimal(usage?.notes ?? 0),
                chevron: false,
              ),
              ListRow(
                title: context.l10n.photos,
                value: context.decimal(usage?.photos ?? 0),
                chevron: false,
              ),
              ListRow(
                title: context.l10n.folders,
                value: context.decimal(usage?.folders ?? 0),
                chevron: false,
              ),
              ListRow(
                title: context.l10n.recentlyDeleted,
                value: context.decimal(usage?.deleted ?? 0),
                chevron: false,
              ),
              if ((usage?.deleted ?? 0) > 0)
                ListRow(
                  title: context.l10n.emptyRecentlyDeleted,
                  titleColor: colors.destructive,
                  chevron: false,
                  onTap: _empty,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CategoryLabel extends StatelessWidget {
  const _CategoryLabel(this.title, this.bytes, this.color);
  final String title;
  final int bytes;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(CupertinoIcons.circle_fill, size: 9, color: color),
      const SizedBox(width: 5),
      Text(title, style: NotesText.footnote),
      const SizedBox(width: 5),
      Text(
        formatBytes(bytes, context.l10n),
        style: NotesText.footnote.copyWith(color: NotesColors.of(context).secondaryLabel),
      ),
    ],
  );
}
