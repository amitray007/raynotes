import 'package:flutter/cupertino.dart';

import '../theme/tokens.dart';
import 'widgets/notes_page.dart';

const _guide = [
  (
    'Folders',
    'Folders keep related notes together. Open the Folders list, tap New Folder, and name it. Move a note with the Move button in its menu. Deleting a folder sends its notes to Recently Deleted.',
  ),
  (
    'Checklists',
    'Start a line with “[] ” or use the checklist button in the toolbar. Tap the circle to tick an item. In Settings, choose whether ticked items stay in place or sink to the bottom.',
  ),
  (
    'Formatting',
    'Type “# ” for a heading, “- ” for a bullet, and “1. ” for a numbered list. Select text to make it bold or italic. With a keyboard, press Ctrl or Cmd with Shift and T for a title, H for a heading, J for a subheading, B for body text, or L for a checklist.',
  ),
  (
    'Links and tags',
    'Select text and press Ctrl or Cmd with K, or use the link button, to add a web address. Type “>>” to link to another note. Write #word anywhere to tag a note, then find it by tag in the Folders list.',
  ),
  (
    'Locking',
    'Lock a note from its menu. Locked notes use one password on all your devices. The password is never stored or sent, so Raynotes cannot recover it if you forget it. Change it in Settings.',
  ),
  (
    'Sync',
    'Sync keeps your devices in step through your own Cloudflare R2 bucket. Enter the server address and token in Settings, then tap Sync Now. Without sync, notes stay on this device.',
  ),
  (
    'Backup',
    'Export Backup saves every note, folder, and photo to one file. Locked notes stay locked inside it. Import Backup adds the notes from a file and keeps the newer version when a note is in both places.',
  ),
];

/// A short, read-only guide to the app.
class UserGuideScreen extends StatelessWidget {
  const UserGuideScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return NotesPage(
      title: 'User Guide',
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 0, NotesMetrics.gutter, 40),
          sliver: SliverList.list(
            children: [
              for (final (title, body) in _guide) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                  child: Text(title, style: NotesText.headline.copyWith(color: colors.label)),
                ),
                Text(body, style: NotesText.body.copyWith(color: colors.secondaryLabel)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
