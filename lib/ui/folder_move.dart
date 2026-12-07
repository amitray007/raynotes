import 'package:flutter/material.dart';

import '../app.dart';
import '../data/folder_tree.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'folder_editor.dart';
import 'widgets/dialogs.dart';
import 'widgets/folder_glyph.dart';
import 'widgets/glass.dart';
import 'widgets/inset_group.dart';

Future<void> openMoveFolder(BuildContext context, Folder folder, int count) async {
  final scope = AppScope.of(context);
  final destination = await showFolderPage<_Destination>(
    context,
    (_) => _MoveFolder(store: scope.store, folder: folder, count: count),
  );
  if (destination == null) return;
  if (await scope.store.moveFolder(folder.id, destination.id)) {
    scope.sync.noteLocalChange();
  } else if (context.mounted) {
    await showNotice(
      context,
      title: 'Folder Cannot Be Moved',
      message: 'Choose an available folder.',
    );
  }
}

// A destination with a null id means the root. A null result cancels.
class _Destination {
  const _Destination(this.id);
  final String? id;
}

class _MoveFolder extends StatefulWidget {
  const _MoveFolder({required this.store, required this.folder, required this.count});

  final NotesStore store;
  final Folder folder;
  final int count;

  @override
  State<_MoveFolder> createState() => _MoveFolderState();
}

class _MoveFolderState extends State<_MoveFolder> {
  late final _tree = widget.store.watchFolders().map(FolderTree.new);

  void _select(String? id) => Navigator.of(context).pop(_Destination(id));

  Future<void> _createDestination() async {
    final folder = await openFolderEditor(context);
    if (mounted && folder != null) _select(folder.id);
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final count = widget.count;
    return StreamBuilder<FolderTree>(
      stream: _tree,
      builder: (context, snapshot) {
        final tree = snapshot.data;
        final source = tree?[widget.folder.id] ?? widget.folder;
        final blocked = tree?.subtreeIds(source.id) ?? const <String>{};
        return FolderPage(
          title: 'Move Folder',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
              child: Row(
                children: [
                  FolderGlyph(appearance: source.appearance, size: 52),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          source.name,
                          style: NotesText.title3.copyWith(color: colors.label),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          count == 0 ? 'No Notes' : '$count ${count == 1 ? 'Note' : 'Notes'}',
                          style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            InsetGroup(
              header: const SectionHeader(title: 'Destination'),
              separatorEndIndent: 16,
              children: [
                ListRow(
                  title: 'New Folder',
                  titleColor: colors.accent,
                  icon: NotesIcons.newFolder,
                  onTap: _createDestination,
                ),
                ListRow(
                  title: 'All Folders',
                  icon: NotesIcons.allNotes,
                  onTap: () => _select(null),
                ),
                if (tree != null)
                  for (final (:folder, :depth) in tree.rows())
                    ListRow(
                      title: folder.name,
                      indent: folderIndent(depth),
                      leading: FolderGlyph(appearance: folder.appearance),
                      titleColor: blocked.contains(folder.id) ? colors.tertiaryLabel : null,
                      onTap: blocked.contains(folder.id) ? null : () => _select(folder.id),
                    ),
              ],
            ),
          ],
        );
      },
    );
  }
}
