import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;

import '../l10n/strings.dart';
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
    (_) => _DestinationSheet(store: scope.store, folder: folder, count: count),
  );
  if (destination == null) return;
  if (await scope.store.moveFolder(folder.id, destination.id)) {
    scope.sync.noteLocalChange();
  } else if (context.mounted) {
    await showNotice(
      context,
      title: context.l10n.folderCannotBeMoved,
      message: context.l10n.chooseAnAvailableFolder,
    );
  }
}

Future<String?> chooseNoteDestination(BuildContext context, List<NoteListItem> notes) async {
  final store = AppScope.of(context).store;
  final result = await showFolderPage<_Destination>(
    context,
    (_) => _DestinationSheet(store: store, notes: notes, count: notes.length),
  );
  return result?.id;
}

// A destination with a null id means the root. A null result cancels.
class _Destination {
  const _Destination(this.id);
  final String? id;
}

class _DestinationSheet extends StatefulWidget {
  const _DestinationSheet({
    required this.store,
    this.folder,
    this.notes = const [],
    required this.count,
  });

  final NotesStore store;
  final Folder? folder;
  final List<NoteListItem> notes;
  final int count;

  @override
  State<_DestinationSheet> createState() => _DestinationSheetState();
}

class _DestinationSheetState extends State<_DestinationSheet> {
  var _expanded = true;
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
        final original = widget.folder;
        final source = original == null ? null : tree?[original.id] ?? original;
        final notes = widget.notes;
        final title =
            source?.localizedName(context.l10n) ??
            (notes.length == 1 ? notes.first.title : context.l10n.noteCount(count));
        final blocked = source == null
            ? const <String>{}
            : tree?.subtreeIds(source.id) ?? const <String>{};
        return FolderPage(
          title: source == null ? context.l10n.moveToFolder : context.l10n.moveFolder,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
              child: Row(
                children: [
                  if (source != null)
                    FolderGlyph(appearance: source.appearance, size: 52)
                  else
                    Icon(CupertinoIcons.doc_text, size: 44, color: colors.accent),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title.isEmpty ? context.l10n.newNote : title,
                          style: NotesText.title3.copyWith(color: colors.label),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (source != null)
                          Text(
                            count == 0 ? context.l10n.noNotes : context.l10n.noteCount(count),
                            style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                          )
                        else if (notes.length > 1)
                          Text(
                            notes
                                .map((n) => n.title.isEmpty ? context.l10n.newNote : n.title)
                                .join(', '),
                            style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            InsetGroup(
              header: SectionHeader(
                title: source == null ? context.l10n.folders : context.l10n.destination,
              ),
              separatorEndIndent: 16,
              children: [
                ListRow(
                  title: context.l10n.newFolder,
                  titleColor: colors.accent,
                  icon: NotesIcons.newFolder,
                  onTap: _createDestination,
                ),
                ListRow(
                  title: context.l10n.allFolders,
                  icon: NotesIcons.allNotes,
                  chevron: false,
                  trailing: source == null
                      ? Icon(
                          _expanded ? CupertinoIcons.chevron_down : NotesIcons.forward(context),
                          size: 15,
                          color: colors.secondaryLabel,
                        )
                      : null,
                  onTap: source == null
                      ? () => setState(() => _expanded = !_expanded)
                      : () => _select(null),
                ),
                if (tree != null && _expanded)
                  for (final (:folder, :depth) in tree.rows())
                    ListRow(
                      title: folder.localizedName(context.l10n),
                      indent: folderIndent(source == null ? depth + 1 : depth),
                      leading: FolderGlyph(appearance: folder.appearance),
                      chevron: false,
                      trailing: notes.isNotEmpty && notes.every((n) => n.folderId == folder.id)
                          ? Icon(CupertinoIcons.check_mark, color: colors.accent)
                          : null,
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
