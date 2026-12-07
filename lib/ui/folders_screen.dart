import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../app.dart';
import '../data/folder_tree.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'folder_editor.dart';
import 'folder_move.dart';
import 'notes_screen.dart';
import 'settings_screen.dart';
import 'widgets/action_menu.dart';
import 'widgets/dialogs.dart';
import 'widgets/folder_glyph.dart';
import 'widgets/glass.dart';
import 'widgets/inset_group.dart';
import 'widgets/notes_page.dart';

class FoldersScreen extends StatefulWidget {
  const FoldersScreen({super.key});

  @override
  State<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends State<FoldersScreen> {
  bool _collapsed = false;
  bool _editing = false;
  final _collapsedFolders = <String>{};
  NotesStore? _store;
  late Stream<FolderTree> _folders;
  late Stream<List<Note>> _notes;
  late Stream<List<Note>> _trash;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store;
    if (identical(store, _store)) return;
    _store = store;
    _folders = store.watchFolders().map(FolderTree.new);
    _notes = store.watchNotes();
    _trash = store.watchNotes(trash: true);
  }

  Widget _dim(Widget row) =>
      _editing ? Opacity(opacity: 0.4, child: IgnorePointer(child: row)) : row;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return StreamBuilder<FolderTree>(
      stream: _folders,
      builder: (context, folderSnap) => StreamBuilder<List<Note>>(
        stream: _notes,
        builder: (context, noteSnap) => StreamBuilder<List<Note>>(
          stream: _trash,
          builder: (context, trashSnap) {
            final tree = folderSnap.data;
            final notes = noteSnap.data ?? const <Note>[];
            final counts = <String, int>{};
            for (final n in notes) {
              counts[n.folderId] = (counts[n.folderId] ?? 0) + 1;
            }
            final tags = (notes.expand((n) => n.tags).toSet().toList()..sort());
            return NotesPage(
              title: 'Folders',
              showBack: false,
              trailing: [
                GlassIconButton(
                  icon: NotesIcons.newFolder,
                  label: 'New Folder',
                  onPressed: () => openFolderEditor(context),
                ),
                if (_editing)
                  GlassIconButton(
                    icon: NotesIcons.done,
                    label: 'Done',
                    filled: true,
                    onPressed: () => setState(() => _editing = false),
                  )
                else
                  GlassTextButton(label: 'Edit', onPressed: () => setState(() => _editing = true)),
              ],
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: NotesMetrics.gutter),
                    child: SectionHeader(
                      title: 'All Folders',
                      collapsed: _collapsed,
                      onToggle: () => setState(() => _collapsed = !_collapsed),
                    ),
                  ),
                ),
                if (!_collapsed) ...[
                  SliverToBoxAdapter(
                    child: InsetGroup(
                      separatorEndIndent: 16,
                      children: [
                        _dim(
                          ListRow(
                            title: 'All Notes',
                            icon: NotesIcons.allNotes,
                            value: '${notes.length}',
                            onTap: _editing ? null : () => _push(context, const AllNotesScope()),
                          ),
                        ),
                        if (tree != null)
                          for (final (:folder, :depth) in tree.rows(collapsed: _collapsedFolders))
                            _FolderTile(
                              key: ValueKey(folder.id),
                              folder: folder,
                              depth: depth,
                              count: counts[folder.id] ?? 0,
                              editing: _editing,
                              collapsed: _collapsedFolders.contains(folder.id),
                              onToggle: tree.hasChildren(folder.id)
                                  ? () => _toggleFolder(folder.id)
                                  : null,
                              onOpen: () => _push(context, FolderScope(folder)),
                              onAction: (action) => _folderAction(
                                context,
                                folder,
                                action,
                                count: counts[folder.id] ?? 0,
                                hasChildren: tree.hasChildren(folder.id),
                              ),
                            ),
                      ],
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: InsetGroup(
                      children: [
                        _dim(
                          ListRow(
                            title: 'Pinned',
                            icon: NotesIcons.pin,
                            value: '${notes.where((n) => n.pinned).length}',
                            onTap: _editing ? null : () => _push(context, const PinnedScope()),
                          ),
                        ),
                        _dim(
                          ListRow(
                            title: 'Recently Deleted',
                            icon: NotesIcons.trash,
                            value: '${trashSnap.data?.length ?? 0}',
                            onTap: _editing ? null : () => _push(context, const TrashScope()),
                          ),
                        ),
                        _dim(
                          ListRow(
                            title: 'Settings',
                            icon: NotesIcons.settings,
                            onTap: _editing
                                ? null
                                : () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (tags.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        NotesMetrics.gutter,
                        0,
                        NotesMetrics.gutter,
                        20,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SectionHeader(title: 'Tags'),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final tag in tags)
                                _TagChip(
                                  label: '#$tag',
                                  onTap: () => _push(context, TagScope(tag)),
                                  colors: colors,
                                ),
                            ],
                          ),
                        ],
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

  void _push(BuildContext context, NotesScope scope) =>
      Navigator.of(context).push(notesRoute(scope));

  void _toggleFolder(String id) => setState(() {
    if (!_collapsedFolders.remove(id)) _collapsedFolders.add(id);
  });

  void _folderAction(
    BuildContext context,
    Folder folder,
    _FolderAction action, {
    required int count,
    required bool hasChildren,
  }) {
    switch (action) {
      case _FolderAction.edit:
        openFolderEditor(context, folder: folder);
      case _FolderAction.add:
        openFolderEditor(context, parentId: folder.id);
      case _FolderAction.move:
        openMoveFolder(context, folder, count);
      case _FolderAction.delete:
        _delete(context, folder, hasChildren);
    }
  }

  Future<void> _delete(BuildContext context, Folder folder, bool hasChildren) async {
    final scope = AppScope.of(context);
    final ok = await confirmDestructive(
      context,
      title: 'Delete Folder?',
      message: hasChildren
          ? 'This deletes the folder and its subfolders. All their notes will move to Recently Deleted.'
          : 'Its notes will move to Recently Deleted.',
      actionLabel: 'Delete Folder',
    );
    if (!ok) return;
    await scope.store.removeFolder(folder.id);
    scope.sync.noteLocalChange();
  }
}

enum _FolderAction { edit, add, move, delete }

const _edit = MenuAction(_FolderAction.edit, 'Edit Folder', icon: CupertinoIcons.pencil);
const _add = MenuAction(_FolderAction.add, 'Add Folder', icon: NotesIcons.newFolder);
const _move = MenuAction(_FolderAction.move, 'Move Folder', icon: NotesIcons.move);
const _remove = MenuAction(
  _FolderAction.delete,
  'Delete',
  icon: NotesIcons.trash,
  destructive: true,
);

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    super.key,
    required this.folder,
    required this.depth,
    required this.count,
    required this.editing,
    required this.collapsed,
    required this.onToggle,
    required this.onOpen,
    required this.onAction,
  });

  final Folder folder;
  final int depth;
  final int count;
  final bool editing;
  final bool collapsed;
  final VoidCallback? onToggle;
  final VoidCallback onOpen;
  final ValueChanged<_FolderAction> onAction;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final locked = folder.id == defaultFolderId;
    final row = ListRow(
      title: folder.name,
      value: '$count',
      indent: folderIndent(depth),
      leading: FolderGlyph(appearance: folder.appearance),
      onTap: editing ? null : onOpen,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onToggle != null)
            IconButton(
              tooltip: collapsed ? 'Expand ${folder.name}' : 'Collapse ${folder.name}',
              onPressed: onToggle,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              padding: EdgeInsets.zero,
              icon: Icon(
                collapsed ? NotesIcons.chevron : NotesIcons.chevronDown,
                size: 15,
                color: colors.accent,
              ),
            ),
          if (editing)
            ActionMenu<_FolderAction>(
              actions: locked ? const [_edit, _add] : const [_move, _edit, _add, _remove],
              onSelected: onAction,
              builder: (context, open) => IconButton(
                tooltip: 'Folder options',
                onPressed: open,
                constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                padding: EdgeInsets.zero,
                icon: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.accent, width: 1.4),
                  ),
                  child: Icon(NotesIcons.more, size: 16, color: colors.accent),
                ),
              ),
            ),
        ],
      ),
    );
    if (editing) return row;
    final actions = locked ? const [_edit, _add] : const [_move, _edit, _remove];
    final preview = lg.GlassContextMenu(
      longPressDuration: const Duration(milliseconds: 450),
      originSlotColor: colors.groupedBackground,
      previewBuilder: (context) => _FolderPreview(folder: folder, count: count),
      actions: [
        for (final action in actions)
          lg.GlassContextMenuAction(
            icon: Icon(action.icon),
            isDestructive: action.destructive,
            onPressed: () => onAction(action.value),
            child: Text(action.label),
          ),
      ],
      child: row,
    );
    if (locked) return preview;
    return Slidable(
      key: ValueKey('swipe-${folder.id}'),
      endActionPane: ActionPane(
        motion: const BehindMotion(),
        extentRatio: (270 / (MediaQuery.sizeOf(context).width - NotesMetrics.gutter * 2)).clamp(
          0.0,
          0.92,
        ),
        children: [
          for (final (action, label, color) in const [
            (_edit, 'Edit', Color(0xFFF59626)),
            (_move, 'Move', Color(0xFF625CDB)),
            (_remove, 'Delete', Color(0xFFFF383C)),
          ])
            _Pill(
              label: label,
              icon: action.icon!,
              color: color,
              onTap: () => onAction(action.value),
            ),
        ],
      ),
      child: preview,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.icon, required this.color, required this.onTap});

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Center(
        child: Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            onTap: () {
              Slidable.of(context)?.close();
              onTap();
            },
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 3),
              height: 43,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(22)),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 17, color: const Color(0xFFFFFFFF)),
                  const SizedBox(width: 4),
                  Text(label, style: NotesText.footnote.copyWith(color: const Color(0xFFFFFFFF))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderPreview extends StatelessWidget {
  const _FolderPreview({required this.folder, required this.count});

  final Folder folder;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final viewport = MediaQuery.sizeOf(context);
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: (viewport.width - 32).clamp(0.0, 400.0),
        height: (viewport.height * 0.38).clamp(128.0, 330.0),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: colors.cell,
          borderRadius: BorderRadius.circular(NotesMetrics.groupRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Center(child: FolderGlyph(appearance: folder.appearance, size: 72)),
            ),
            Text(
              folder.name,
              style: NotesText.title2.copyWith(color: colors.label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              count == 0 ? 'No Notes' : '$count ${count == 1 ? 'Note' : 'Notes'}',
              style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
            ),
          ],
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, required this.onTap, required this.colors});

  final String label;
  final VoidCallback onTap;
  final NotesColors colors;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(color: colors.cell, borderRadius: BorderRadius.circular(18)),
        child: Text(label, style: NotesText.subheadline.copyWith(color: colors.label)),
      ),
    );
  }
}
