import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Scaffold;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../data/note_content.dart';
import '../../data/store.dart';
import '../../theme/tokens.dart';
import '../widgets/dialogs.dart';

const _tips = [
  'Welcome to Raynotes',
  'Use Aa to format text, add headings, and highlight what matters.',
  'Tap the checklist button to make a list you can tick off. Use the paperclip to add photos and files.',
  'Write an expression like 12 × 3 = to get a math result. Pick a mode in the note’s More menu.',
  'Organize notes in folders or add a #tag as you write. Search from Folders to find them again.',
  'Use Settings to export a backup or set up sync. You can lock private notes with a password.',
];

Future<void> showWelcome(
  NavigatorState navigator,
  NotesStore store, {
  required VoidCallback onSeeded,
}) async {
  if (!await store.prepareWelcome(noteDocumentFromLines(_tips)) || !navigator.mounted) return;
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
      if (mounted) await showNotice(context, title: 'Couldn’t Save Setup');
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
                      padding: const EdgeInsets.fromLTRB(28, 36, 28, 20),
                      children: [
                        Center(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Image.asset('assets/icon.png', width: 76, height: 76),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Semantics(
                          header: true,
                          child: Text(
                            'Welcome to Raynotes',
                            textAlign: TextAlign.center,
                            style: NotesText.largeTitle.copyWith(color: colors.label),
                          ),
                        ),
                        const SizedBox(height: 24),
                        const _Feature(
                          CupertinoIcons.pencil,
                          'Make it a note',
                          'Write, format text, and add photos or files.',
                        ),
                        const _Feature(
                          CupertinoIcons.checkmark_circle,
                          'Keep track',
                          'Make checklists and organize notes in folders.',
                        ),
                        const _Feature(
                          CupertinoIcons.equal_circle,
                          'Do the math',
                          'Type an expression with an equals sign.',
                        ),
                        const _Feature(
                          CupertinoIcons.lock,
                          'Keep notes private',
                          'Store notes on your device and lock any note with a password.',
                        ),
                        const _Feature(
                          CupertinoIcons.arrow_2_circlepath,
                          'Back up and sync',
                          'Export a backup or sync to your own storage.',
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                    child: SizedBox(
                      width: double.infinity,
                      child: lg.GlassButton.custom(
                        label: 'Continue',
                        style: lg.GlassButtonStyle.prominent,
                        surfaceStyle: lg.GlassSurfaceStyle.solid,
                        shape: const lg.LiquidRoundedRectangle(borderRadius: 25),
                        onTap: _finish,
                        enabled: !_saving,
                        height: 50,
                        child: const Text('Continue', style: NotesText.headline),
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
