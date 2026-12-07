import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../data/backup.dart';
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measure();
  }

  Future<void> _measure() async {
    final usage = await measureStorage(AppScope.of(context).store);
    if (mounted) setState(() => _usage = usage);
  }

  Future<void> _empty() async {
    final scope = AppScope.of(context);
    final ok = await confirmDestructive(
      context,
      title: 'Empty Recently Deleted?',
      message: 'These notes will be deleted. This action can’t be undone.',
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
            header: const SectionHeader(title: 'On This Device'),
            separatorIndent: 16,
            children: [
              ListRow(
                title: 'Notes',
                value: usage == null ? '' : '${usage.notes} · ${formatBytes(usage.noteBytes)}',
                chevron: false,
              ),
              ListRow(
                title: 'Photos',
                value: usage == null ? '' : '${usage.photos} · ${formatBytes(usage.photoBytes)}',
                chevron: false,
              ),
              ListRow(title: 'Folders', value: '${usage?.folders ?? ''}', chevron: false),
              ListRow(title: 'Recently Deleted', value: '${usage?.deleted ?? ''}', chevron: false),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: InsetGroup(
            footer: 'Photos are stored inside their notes. Deleted notes leave Recently Deleted after 30 days.',
            children: [
              ListRow(
                title: 'Empty Recently Deleted',
                titleColor: usage == null || usage.deleted == 0
                    ? colors.tertiaryLabel
                    : colors.destructive,
                chevron: false,
                onTap: usage == null || usage.deleted == 0 ? null : _empty,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
