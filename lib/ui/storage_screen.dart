import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../data/backup.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'note_actions.dart' show showToast;
import 'widgets/dialogs.dart';
import 'widgets/inset_group.dart';
import 'widgets/notes_page.dart';

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store;
    if (_store == store) return;
    _store = store;
    _measure();
  }

  Future<void> _measure() async {
    final usage = await measureStorage(_store!);
    if (mounted) setState(() => _usage = usage);
  }

  Future<void> _empty() async {
    final scope = AppScope.of(context);
    final ok = await confirmDestructive(
      context,
      title: 'Empty Recently Deleted?',
      message: 'This permanently deletes all folders and notes in Recently Deleted.',
      actionLabel: 'Empty',
    );
    if (!ok) return;
    await scope.store.emptyTrash();
    scope.sync.noteLocalChange();
    await _measure();
    if (mounted) showToast(context, 'Recently Deleted Emptied');
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final usage = _usage;
    return NotesPage(
      title: 'Storage',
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
                        formatBytes(usage.noteBytes + usage.photoBytes),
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
                          _CategoryLabel('Notes', usage.noteBytes, const Color(0xffedaf28)),
                          if (usage.photoBytes > 0)
                            _CategoryLabel('Photos', usage.photoBytes, const Color(0xffad71d8)),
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
        if (usage != null && usage.noteSizes.isNotEmpty) ...[
          const SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(child: SectionHeader(title: 'Notes')),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            sliver: SliverList.builder(
              itemCount: usage.noteSizes.length,
              itemBuilder: (_, i) {
                final note = usage.noteSizes[i];
                return ClipRRect(
                  borderRadius: BorderRadius.vertical(
                    top: i == 0 ? const Radius.circular(24) : Radius.zero,
                    bottom: i == usage.noteSizes.length - 1
                        ? const Radius.circular(24)
                        : Radius.zero,
                  ),
                  child: ListRow(
                    title: note.title.isEmpty ? 'New Note' : note.title,
                    value: formatBytes(note.bytes),
                    chevron: false,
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
                ? 'Deleted folders and notes are kept for 30 days.'
                : null,
            children: [
              ListRow(title: 'Notes', value: '${usage?.notes ?? 0}', chevron: false),
              ListRow(title: 'Photos', value: '${usage?.photos ?? 0}', chevron: false),
              ListRow(title: 'Folders', value: '${usage?.folders ?? 0}', chevron: false),
              ListRow(title: 'Recently Deleted', value: '${usage?.deleted ?? 0}', chevron: false),
              if ((usage?.deleted ?? 0) > 0)
                ListRow(
                  title: 'Empty Recently Deleted',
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
        formatBytes(bytes),
        style: NotesText.footnote.copyWith(color: NotesColors.of(context).secondaryLabel),
      ),
    ],
  );
}
