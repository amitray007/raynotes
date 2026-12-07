import 'package:appflowy_editor/appflowy_editor.dart' show safeLaunchUrl;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show LicensePage, Theme;
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../app.dart';
import '../../theme/tokens.dart';
import '../backup_actions.dart';
import '../import_markdown.dart';
import '../note_actions.dart' show showToast;
import '../user_guide_screen.dart' deferred as guide;
import '../widgets/inset_group.dart';
import 'page.dart';

class BackupPage extends StatelessWidget {
  const BackupPage({super.key});
  @override
  Widget build(BuildContext context) => SettingsPage('Backup', [
    InsetGroup(
      header: const SectionHeader(title: 'Local Backup'),
      separatorIndent: 16,
      children: [
        StreamBuilder(
          stream: AppScope.of(context).store.watchMeta<int>('backup.lastExport'),
          builder: (_, snap) => ListRow(
            title: 'Last Export',
            value: snap.data == null
                ? 'Never'
                : DateFormat.yMMMd().add_jm().format(
                    DateTime.fromMillisecondsSinceEpoch(snap.data!),
                  ),
            chevron: false,
          ),
        ),
        ListRow(title: 'Export Backup', onTap: () => exportBackup(context)),
        ListRow(title: 'Import Backup', onTap: () => importBackup(context)),
      ],
    ),
    InsetGroup(
      children: [ListRow(title: 'Import Markdown…', onTap: () => importMarkdownFiles(context))],
    ),
  ]);
}

class HelpGroup extends StatelessWidget {
  const HelpGroup({super.key});
  @override
  Widget build(BuildContext context) => InsetGroup(
    header: const SectionHeader(title: 'Help'),
    children: [
      // The guide loads on first open to keep it out of the web start-up bundle.
      ListRow(
        title: 'User Guide',
        leading: const SettingsIcon(CupertinoIcons.book_fill, Color(0xff565ed3)),
        onTap: () => _openGuide(context),
      ),
      ListRow(
        title: 'Send Feedback',
        leading: const SettingsIcon(CupertinoIcons.envelope_fill, Color(0xff2488f8)),
        onTap: () => safeLaunchUrl('https://github.com/amitray007/raynotes/issues'),
      ),
    ],
  );
}

Future<void> _openGuide(BuildContext context) async {
  try {
    await guide.loadLibrary();
  } catch (_) {
    if (context.mounted) showToast(context, 'Couldn’t Load User Guide');
    return;
  }
  if (context.mounted) openSettingsPage(context, guide.UserGuideScreen());
}

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});
  @override
  Widget build(BuildContext context) => SettingsPage('About', [
    InsetGroup(
      separatorIndent: 16,
      children: [
        FutureBuilder(
          future: PackageInfo.fromPlatform(),
          builder: (_, info) =>
              ListRow(title: 'Version', value: info.data?.version, chevron: false),
        ),
        const ListRow(title: 'Storage', value: 'On this device', chevron: false),
        const ListRow(title: 'Sync', value: 'Cloudflare R2', chevron: false),
        const ListRow(title: 'Font', value: 'Inter', chevron: false),
        const DestinationRow(
          'Licenses',
          CupertinoIcons.doc_text_fill,
          Color(0xff75808e),
          _Licenses(),
        ),
      ],
    ),
  ]);
}

class _Licenses extends StatelessWidget {
  const _Licenses();
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = NotesColors.of(context);
    return Theme(
      data: theme.copyWith(
        appBarTheme: theme.appBarTheme.copyWith(
          centerTitle: true,
          backgroundColor: colors.groupedBackground,
          foregroundColor: colors.label,
          titleTextStyle: NotesText.headline.copyWith(color: colors.label),
        ),
        listTileTheme: theme.listTileTheme.copyWith(tileColor: colors.cell),
      ),
      child: const LicensePage(applicationName: 'Raynotes'),
    );
  }
}
