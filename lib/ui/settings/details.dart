import 'package:appflowy_editor/appflowy_editor.dart' show safeLaunchUrl;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show LicensePage, Theme;
import 'package:package_info_plus/package_info_plus.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../note_actions.dart' show showToast;
import '../user_guide_screen.dart' deferred as guide;
import '../widgets/inset_group.dart';
import 'page.dart';

class HelpGroup extends StatelessWidget {
  const HelpGroup({super.key});
  @override
  Widget build(BuildContext context) => InsetGroup(
    header: SettingsSectionLabel(context.l10n.help),
    children: [
      // The guide loads on first open to keep it out of the web start-up bundle.
      ListRow(
        title: context.l10n.userGuide,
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
    if (context.mounted) showToast(context, context.l10n.couldntLoadUserGuide);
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
    return SettingsPage(context.l10n.about, [
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 26),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Image.asset('assets/icon.png', width: 80, height: 80),
            ),
            const SizedBox(height: 12),
            Text(context.l10n.appName, style: NotesText.title1.copyWith(color: colors.label)),
            FutureBuilder(
              future: _info,
              builder: (_, info) {
                final version = info.data?.version;
                return Text(
                  info.hasError
                      ? context.l10n.versionUnavailable
                      : version == null
                      ? ' '
                      : context.l10n.versionNumber(version),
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
            title: context.l10n.whatsNew,
            leading: const SettingsIcon(CupertinoIcons.sparkles, Color(0xffbd8e18)),
            onTap: () => safeLaunchUrl('$_repository/releases'),
          ),
        ],
      ),
      InsetGroup(
        header: SettingsSectionLabel(context.l10n.contact),
        children: [
          ListRow(
            title: context.l10n.sendFeedback,
            leading: const SettingsIcon(CupertinoIcons.envelope_fill, Color(0xff2488f8)),
            onTap: () => safeLaunchUrl('$_repository/issues'),
          ),
          ListRow(
            title: context.l10n.sourceCode,
            leading: const SettingsIcon(
              CupertinoIcons.chevron_left_slash_chevron_right,
              Color(0xff565ed3),
            ),
            onTap: () => safeLaunchUrl(_repository),
          ),
        ],
      ),
      InsetGroup(
        header: SettingsSectionLabel(context.l10n.legal),
        children: [
          DestinationRow(
            context.l10n.privacy,
            CupertinoIcons.lock_shield_fill,
            Color(0xff565ed3),
            _Privacy(),
          ),
          DestinationRow(
            context.l10n.licenses,
            CupertinoIcons.doc_text_fill,
            Color(0xff75808e),
            _Licenses(),
          ),
        ],
      ),
    ]);
  }
}

class _Privacy extends StatelessWidget {
  const _Privacy();

  @override
  Widget build(BuildContext context) => SettingsPage(context.l10n.privacy, [
    InsetGroup(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            context.l10n.privacyMessage,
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
