import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Scaffold;

import '../../l10n/strings.dart';
import '../../app.dart';
import '../../data/models.dart';
import '../../data/preferences.dart';
import '../../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/inset_group.dart';
import 'page.dart';

class MathResultsPage extends StatelessWidget {
  const MathResultsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return SettingsPage(context.l10n.mathResults, [
      StreamBuilder(
        stream: store.watchDefaultMathResults(),
        initialData: MathResults.suggest,
        builder: (_, snap) => ChoiceGroup(
          current: snap.requireData,
          options: {for (final mode in MathResults.values) mode: mode.localizedLabel(context.l10n)},
          onChanged: store.setDefaultMathResults,
          footer: switch (snap.requireData) {
            MathResults.suggest => context.l10n.resultsAreSuggestedWhenYouTypeAnMessage,
            MathResults.insert => context.l10n.resultsAreInsertedWhenYouTypeAnMessage,
            MathResults.off => context.l10n.newNotesWontShowMathResults,
          },
        ),
      ),
      InsetGroup(
        children: [
          ListRow(
            title: context.l10n.mathExamples,
            onTap: () => openSettingsPage(context, const MathExamplesPage()),
          ),
        ],
      ),
    ]);
  }
}

class MathExamplesPage extends StatelessWidget {
  const MathExamplesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    Widget heading(String text) =>
        Text(text, style: NotesText.headline.copyWith(color: colors.label));
    Widget example(String expression, String result) => Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$expression = '),
          TextSpan(
            text: result,
            style: TextStyle(color: colors.accent, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: colors.editorBackground,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: GlassIconButton(
                icon: NotesIcons.back(context),
                label: context.l10n.back,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: DefaultTextStyle(
                style: NotesText.body.copyWith(color: colors.label, height: 1.5),
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  children: [
                    Text(
                      context.l10n.mathExamples,
                      style: NotesText.largeTitle.copyWith(color: colors.label),
                    ),
                    const SizedBox(height: 8),
                    heading(context.l10n.howItWorks),
                    Text(context.l10n.writeASumOnALineAndMessage),
                    const SizedBox(height: 16),
                    Text(context.l10n.tapTheSuggestedAnswerToKeepItMessage),
                    const SizedBox(height: 24),
                    heading(context.l10n.arithmetic),
                    example('2 + 2 * 2', '6'),
                    example('(12 + 8) * 3', '60'),
                    example('12 × 4', '48'),
                    example('36 ÷ 4', '9'),
                    example('125 + 75 - 30', '170'),
                    const SizedBox(height: 24),
                    heading(context.l10n.percentages),
                    example('1200 × (1 + 0.18)', '1416'),
                    example('1200 × (1 - 0.18)', '984'),
                    example('40 × 1.18', '47.2'),
                    example('120 ÷ 400 × 100', '30'),
                    example('0.2 × 50', '10'),
                    const SizedBox(height: 24),
                    heading(context.l10n.decimalsAndNegativeNumbers),
                    example('0.1 + 0.2', '0.3'),
                    example('(-4 + 0.5) ÷ -2', '1.75'),
                    example('18.75 - 6.5', '12.25'),
                    example('2.5 × -4', '-10'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
