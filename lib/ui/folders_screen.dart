import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../app.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'note_actions.dart';
import 'notes_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'widgets/action_menu.dart';
import 'widgets/bottom_bar.dart';
import 'widgets/dialogs.dart';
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

  Widget _dim(Widget row) =>
      _editing ? Opacity(opacity: 0.4, child: IgnorePointer(child: row)) : row;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final store = scope.store;
    final colors = NotesColors.of(context);
    return StreamBuilder<List<Folder>>(
      stream: store.watchFolders(),
      builder: (context, folderSnap) => StreamBuilder<List<Note>>(
        stream: store.watchNotes(),
        builder: (context, noteSnap) => StreamBuilder<List<Note>>(
          stream: store.watchNotes(trash: true),
          builder: (context, trashSnap) {
            final folders = folderSnap.data ?? const <Folder>[];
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
                  onPressed: () => _newFolder(context),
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
              bottomBar: SearchComposeBar(
                onSearch: () => openSearch(context),
                onCompose: () => createAndOpenNote(context),
              ),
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
                      separatorIndent: 56,
                      children: [
                        _dim(
                          ListRow(
                            title: 'All Notes',
                            icon: NotesIcons.allNotes,
                            value: '${notes.length}',
                            onTap: _editing ? null : () => _push(context, const AllNotesScope()),
                          ),
                        ),
                        for (final folder in folders)
                          _FolderTile(
                            key: ValueKey(folder.id),
                            folder: folder,
                            count: counts[folder.id] ?? 0,
                            editing: _editing,
                            onOpen: () => _push(context, FolderScope(folder)),
                            onRename: () => _rename(context, folder),
                            onDelete: () => _delete(context, folder),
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
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => NotesScreen(scope: scope)));

  Future<void> _newFolder(BuildContext context) async {
    final scope = AppScope.of(context);
    final name = await promptForText(
      context,
      title: 'New Folder',
      message: 'Enter a name for this folder.',
    );
    if (name == null || name.trim().isEmpty) return;
    await scope.store.createFolder(name);
    scope.sync.noteLocalChange();
  }

  Future<void> _rename(BuildContext context, Folder folder) async {
    final scope = AppScope.of(context);
    final name = await promptForText(context, title: 'Rename Folder', initial: folder.name);
    if (name == null || name.trim().isEmpty) return;
    await scope.store.renameFolder(folder.id, name);
    scope.sync.noteLocalChange();
  }

  Future<void> _delete(BuildContext context, Folder folder) async {
    final scope = AppScope.of(context);
    final ok = await confirmDestructive(
      context,
      title: 'Delete Folder?',
      message: 'The folder will be deleted and its notes will move to Recently Deleted.',
      actionLabel: 'Delete Folder',
    );
    if (!ok) return;
    await scope.store.removeFolder(folder.id);
    scope.sync.noteLocalChange();
  }
}

const _renameOrange = Color(0xFFF59626);
const _deleteRed = Color(0xFFFF383C);

/// A user folder row: swipe left for pill actions, long-press for a context
/// menu with a preview, and a "..." menu in edit mode. The built-in Notes
/// folder has none of these.
class _FolderTile extends StatelessWidget {
  const _FolderTile({
    super.key,
    required this.folder,
    required this.count,
    required this.editing,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  final Folder folder;
  final int count;
  final bool editing;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final locked = folder.id == defaultFolderId;
    if (locked) {
      return _dimmed(
        editing,
        ListRow(
          title: folder.name,
          icon: NotesIcons.folder,
          value: '$count',
          onTap: editing ? null : onOpen,
        ),
      );
    }
    final row = ListRow(
      title: folder.name,
      icon: NotesIcons.folder,
      value: '$count',
      onTap: editing ? null : onOpen,
      trailing: editing
          ? Padding(
              padding: const EdgeInsets.only(left: 12),
              child: ActionMenu<String>(
                actions: const [
                  MenuAction('rename', 'Rename'),
                  MenuAction('delete', 'Delete', destructive: true),
                ],
                onSelected: (v) => v == 'rename' ? onRename() : onDelete(),
                builder: (context, open) => Semantics(
                  button: true,
                  label: 'Folder options',
                  child: PressScale(
                    onPressed: open,
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.accent, width: 1.5),
                      ),
                      child: Icon(NotesIcons.more, size: 16, color: colors.accent),
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
    return Slidable(
      key: ValueKey('swipe-${folder.id}'),
      enabled: !editing,
      endActionPane: ActionPane(
        motion: const BehindMotion(),
        extentRatio: (2 * 91 + 3 * 8) / MediaQuery.sizeOf(context).width,
        children: [
          _Pill(
            label: 'Rename',
            icon: CupertinoIcons.pencil,
            color: _renameOrange,
            onTap: onRename,
          ),
          _Pill(label: 'Delete', icon: NotesIcons.trash, color: _deleteRed, onTap: onDelete),
        ],
      ),
      child: lg.GlassContextMenu(
        enabled: !editing,
        longPressDuration: const Duration(milliseconds: 450),
        originSlotColor: colors.groupedBackground,
        previewBuilder: (context) => _FolderPreview(name: folder.name, count: count),
        actions: [
          lg.GlassContextMenuAction(
            icon: const Icon(CupertinoIcons.pencil),
            onPressed: onRename,
            child: const Text('Rename'),
          ),
          lg.GlassContextMenuAction(
            icon: const Icon(NotesIcons.trash),
            isDestructive: true,
            onPressed: onDelete,
            child: const Text('Delete'),
          ),
        ],
        child: row,
      ),
    );
  }

  Widget _dimmed(bool dim, Widget child) =>
      dim ? Opacity(opacity: 0.4, child: IgnorePointer(child: child)) : child;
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
              width: 83,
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
  const _FolderPreview({required this.name, required this.count});

  final String name;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Container(
      width: 300,
      height: 240,
      decoration: BoxDecoration(
        color: colors.cell,
        borderRadius: BorderRadius.circular(NotesMetrics.groupRadius),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(NotesIcons.folder, size: 72, color: colors.accent),
          const SizedBox(height: 12),
          Text(name, style: NotesText.title3.copyWith(color: colors.label)),
          const SizedBox(height: 2),
          Text(
            count == 0 ? 'No Notes' : '$count ${count == 1 ? 'Note' : 'Notes'}',
            style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
          ),
        ],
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
