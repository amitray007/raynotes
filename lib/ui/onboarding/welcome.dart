import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Scaffold;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../l10n/strings.dart';
import '../../data/note_content.dart';
import '../../data/store.dart';
import '../../theme/tokens.dart';
import '../widgets/dialogs.dart';

List<String> _tips(BuildContext context) => [
  context.l10n.welcomeToRaynotes,
  context.l10n.useAaToFormatTextAddHeadingsMessage,
  context.l10n.tapTheChecklistButtonToMakeAMessage,
  context.l10n.writeAnExpressionLike123ToMessage,
  context.l10n.organizeNotesInFoldersOrAddAMessage,
  context.l10n.useSettingsToExportABackupOrMessage,
];

Future<void> showWelcome(
  NavigatorState navigator,
  NotesStore store, {
  required VoidCallback onSeeded,
}) async {
  if (!navigator.mounted) return;
  final tips = _tips(navigator.context);
  if (!await store.prepareWelcome(noteDocumentFromLines(tips)) || !navigator.mounted) return;
  onSeeded();
  await navigator.push<void>(
    CupertinoPageRoute(fullscreenDialog: true, builder: (_) => _Welcome(store)),
  );
}

class _Welcome extends StatefulWidget {
  const _Welcome(this.store);

  final NotesStore store;

  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  bool _saving = false;

  Future<void> _finish() async {
    setState(() => _saving = true);
    try {
      await widget.store.completeWelcome();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) await showNotice(context, title: context.l10n.couldntSaveSetup);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: colors.groupedBackground,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(38, 68, 38, 20),
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            context.l10n.welcomeToRaynotes,
                            style: NotesText.title2.copyWith(color: colors.label),
                          ),
                        ),
                        const SizedBox(height: 24),
                        _Feature(
                          CupertinoIcons.pencil,
                          context.l10n.makeItANote,
                          context.l10n.writeFormatTextAndAddPhotosOrFiles,
                        ),
                        _Feature(
                          CupertinoIcons.checkmark_circle,
                          context.l10n.keepTrack,
                          context.l10n.makeChecklistsAndOrganizeNotesInFolders,
                        ),
                        _Feature(
                          CupertinoIcons.equal_circle,
                          context.l10n.doTheMath,
                          context.l10n.typeAnExpressionWithAnEqualsSign,
                        ),
                        _Feature(
                          CupertinoIcons.lock,
                          context.l10n.keepNotesPrivate,
                          context.l10n.storeNotesOnYourDeviceAndLockMessage,
                        ),
                        _Feature(
                          CupertinoIcons.arrow_2_circlepath,
                          context.l10n.backUpAndSync,
                          context.l10n.exportABackupOrSyncToYourMessage,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      8,
                      20,
                      MediaQuery.sizeOf(context).height >= 700 ? 84 : 20,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: lg.GlassButton.custom(
                        label: context.l10n.continueLabel,
                        style: lg.GlassButtonStyle.prominent,
                        surfaceStyle: lg.GlassSurfaceStyle.solid,
                        shape: const lg.LiquidRoundedRectangle(borderRadius: 26),
                        onTap: _finish,
                        enabled: !_saving,
                        height: 52,
                        child: Text(context.l10n.continueLabel, style: NotesText.headline),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature(this.icon, this.title, this.description);

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 17),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 36, child: Icon(icon, size: 25, color: colors.accent)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: NotesText.headline.copyWith(color: colors.label)),
                Text(
                  description,
                  style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
