import 'package:appflowy_editor/appflowy_editor.dart' show safeLaunchUrl;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show LicensePage, Theme;
import 'package:package_info_plus/package_info_plus.dart';

import '../../theme/tokens.dart';
import '../note_actions.dart' show showToast;
import '../user_guide_screen.dart' deferred as guide;
import '../widgets/inset_group.dart';
import 'page.dart';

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

const _repository = 'https://github.com/amitray007/raynotes';

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  late final _info = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return SettingsPage('About', [
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 26),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Image.asset('assets/icon.png', width: 80, height: 80),
            ),
            const SizedBox(height: 12),
            Text('Raynotes', style: NotesText.title1.copyWith(color: colors.label)),
            FutureBuilder(
              future: _info,
              builder: (_, info) {
                final version = info.data?.version;
                return Text(
                  info.hasError
                      ? 'Version unavailable'
                      : version == null
                      ? ' '
                      : 'Version $version',
                  style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
                );
              },
            ),
          ],
        ),
      ),
      InsetGroup(
        children: [
          ListRow(
            title: 'What’s New',
            leading: const SettingsIcon(CupertinoIcons.sparkles, Color(0xffbd8e18)),
            onTap: () => safeLaunchUrl('$_repository/releases'),
          ),
        ],
      ),
      InsetGroup(
        header: const SectionHeader(title: 'Contact'),
        children: [
          ListRow(
            title: 'Send Feedback',
            leading: const SettingsIcon(CupertinoIcons.envelope_fill, Color(0xff2488f8)),
            onTap: () => safeLaunchUrl('$_repository/issues'),
          ),
          ListRow(
            title: 'Source Code',
            leading: const SettingsIcon(
              CupertinoIcons.chevron_left_slash_chevron_right,
              Color(0xff565ed3),
            ),
            onTap: () => safeLaunchUrl(_repository),
          ),
        ],
      ),
      const InsetGroup(
        header: SectionHeader(title: 'Legal'),
        children: [
          DestinationRow('Privacy', CupertinoIcons.lock_shield_fill, Color(0xff565ed3), _Privacy()),
          DestinationRow('Licenses', CupertinoIcons.doc_text_fill, Color(0xff75808e), _Licenses()),
        ],
      ),
    ]);
  }
}

class _Privacy extends StatelessWidget {
  const _Privacy();

  @override
  Widget build(BuildContext context) => SettingsPage('Privacy', [
    InsetGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'Raynotes stores notes on this device and syncs them to your configured storage when enabled.',
            style: NotesText.body.copyWith(color: NotesColors.of(context).label),
          ),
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
