import 'package:flutter/material.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../sync/sync_engine.dart';
import '../theme/tokens.dart';
import 'note_actions.dart';
import 'notes_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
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
  bool _foldersCollapsed = false;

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
                GlassButtonGroup(
                  children: [
                    BarIcon(
                      icon: NotesIcons.newFolder,
                      label: 'New Folder',
                      onPressed: () => _newFolder(context),
                    ),
                    BarIcon(
                      icon: NotesIcons.settings,
                      label: 'Settings',
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
                    ),
                  ],
                ),
              ],
              bottomBar: SearchComposeBar(
                onSearch: () => openSearch(context),
                onCompose: () => createAndOpenNote(context),
              ),
              slivers: [
                SliverToBoxAdapter(
                  child: ValueListenableBuilder<SyncStatus>(
                    valueListenable: scope.sync.status,
                    builder: (context, status, _) => InsetGroup(
                      header: SectionHeader(
                        title: status.phase == SyncPhase.off ? 'On This Device' : 'Raynotes Sync',
                        collapsed: _foldersCollapsed,
                        onToggle: () => setState(() => _foldersCollapsed = !_foldersCollapsed),
                      ),
                      children: _foldersCollapsed
                          ? const []
                          : [
                              ListRow(
                                title: 'All Notes',
                                icon: NotesIcons.allNotes,
                                value: '${notes.length}',
                                onTap: () => _push(context, const AllNotesScope()),
                              ),
                              for (final folder in folders)
                                GestureDetector(
                                  onLongPress: folder.id == defaultFolderId
                                      ? null
                                      : () => _folderMenu(context, folder),
                                  child: ListRow(
                                    title: folder.name,
                                    icon: NotesIcons.folder,
                                    value: '${counts[folder.id] ?? 0}',
                                    onTap: () => _push(context, FolderScope(folder)),
                                  ),
                                ),
                              ListRow(
                                title: 'Recently Deleted',
                                icon: NotesIcons.trash,
                                value: '${trashSnap.data?.length ?? 0}',
                                onTap: () => _push(context, const TrashScope()),
                              ),
                            ],
                    ),
                  ),
                ),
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

  Future<void> _folderMenu(BuildContext context, Folder folder) async {
    final scope = AppScope.of(context);
    final choice = await showActionMenu<String>(
      context,
      title: folder.name,
      actions: const [
        MenuAction('rename', 'Rename'),
        MenuAction('delete', 'Delete Folder', destructive: true),
      ],
    );
    if (!context.mounted) return;
    if (choice == 'rename') {
      final name = await promptForText(context, title: 'Rename Folder', initial: folder.name);
      if (name != null && name.trim().isNotEmpty) {
        await scope.store.renameFolder(folder.id, name);
      }
    } else if (choice == 'delete') {
      final ok = await confirmDestructive(
        context,
        title: 'Delete Folder?',
        message: 'The folder will be deleted and its notes will move to Recently Deleted.',
        actionLabel: 'Delete Folder',
      );
      if (ok) await scope.store.removeFolder(folder.id);
    }
    scope.sync.noteLocalChange();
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
