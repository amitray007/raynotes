import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Slider, Theme, ThemeMode;

import '../../l10n/strings.dart';
import '../../app.dart';
import '../../data/preferences.dart';
import '../../data/models.dart';
import '../../theme/tokens.dart';
import '../widgets/inset_group.dart';
import 'color_picker.dart';
import 'page.dart';

class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return SettingsPage(context.l10n.appearance, [
      StreamBuilder(
        stream: store.watchThemeMode(),
        initialData: ThemeMode.system,
        builder: (_, snap) {
          final mode = snap.requireData;
          final isDark = mode == ThemeMode.dark || mode == ThemeMode.system && dark;
          return InsetGroup(
            header: SettingsSectionLabel(context.l10n.theme),
            separatorIndent: 16,
            children: [
              Row(
                children: [
                  for (final entry in [ThemeMode.light, ThemeMode.dark])
                    Expanded(
                      child: _PreviewChoice(
                        label: entry == ThemeMode.light ? context.l10n.light : context.l10n.dark,
                        dark: entry == ThemeMode.dark,
                        selected: isDark == (entry == ThemeMode.dark),
                        onTap: () => store.setThemeMode(entry),
                      ),
                    ),
                ],
              ),
              ListRow(
                title: context.l10n.auto,
                chevron: false,
                trailing: CupertinoSwitch(
                  value: mode == ThemeMode.system,
                  activeTrackColor: CupertinoColors.systemGreen,
                  onChanged: (on) => store.setThemeMode(
                    on
                        ? ThemeMode.system
                        : isDark
                        ? ThemeMode.dark
                        : ThemeMode.light,
                  ),
                ),
              ),
            ],
          );
        },
      ),
      InsetGroup(
        separatorIndent: 16,
        children: [
          StreamBuilder(
            stream: store.watchAccent(),
            initialData: AccentPreset.yellow,
            builder: (_, snap) => ListRow(
              title: context.l10n.color,
              trailing: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: snap.requireData.on(Theme.of(context).brightness),
                ),
                child: const SizedBox.square(dimension: 22),
              ),
              onTap: () => showAccentPicker(context, store, snap.requireData),
            ),
          ),
          StreamBuilder(
            stream: store.watchGlassStyle(),
            initialData: GlassStylePref.glass,
            builder: (_, snap) => ListRow(
              title: context.l10n.style,
              value: snap.requireData.localizedLabel(context.l10n),
              onTap: () => openSettingsPage(context, const _StylePage()),
            ),
          ),
          StreamBuilder(
            stream: store.watchFontStep(),
            initialData: defaultFontStep,
            builder: (_, snap) => ListRow(
              title: context.l10n.fontAndSize,
              value: snap.requireData == defaultFontStep
                  ? context.l10n.defaultLabel
                  : '${(17 * noteFontScales[snap.requireData]).round()} pt',
              onTap: () => openSettingsPage(context, const _FontPage()),
            ),
          ),
        ],
      ),
    ]);
  }
}

class _StylePage extends StatelessWidget {
  const _StylePage();
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SettingsPage(context.l10n.style, [
      InsetGroup(
        children: [
          StreamBuilder(
            stream: store.watchGlassStyle(),
            initialData: GlassStylePref.glass,
            builder: (_, snap) => Row(
              children: [
                for (final style in [GlassStylePref.classic, GlassStylePref.glass])
                  Expanded(
                    child: _PreviewChoice(
                      label: style.localizedLabel(context.l10n),
                      dark: dark,
                      style: style,
                      selected: snap.data == style,
                      onTap: () => store.setGlassStyle(style),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      InsetGroup(
        children: [
          StreamBuilder(
            stream: store.watchReduceTransparency(),
            initialData: false,
            builder: (_, snap) => ListRow(
              title: context.l10n.reduceTransparency,
              chevron: false,
              trailing: CupertinoSwitch(
                value: snap.requireData,
                activeTrackColor: CupertinoColors.systemGreen,
                onChanged: store.setReduceTransparency,
              ),
            ),
          ),
        ],
      ),
    ]);
  }
}

class _PreviewChoice extends StatelessWidget {
  const _PreviewChoice({
    required this.label,
    required this.dark,
    required this.selected,
    required this.onTap,
    this.style,
  });
  final String label;
  final bool dark, selected;
  final GlassStylePref? style;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(vertical: 24),
        onPressed: onTap,
        child: ExcludeSemantics(
          child: Column(
            children: [
              CustomPaint(
                size: const Size(72, 136),
                painter: _PhonePainter(dark, style, colors.accent),
              ),
              const SizedBox(height: 10),
              Text(label, style: NotesText.body.copyWith(color: colors.label)),
              const SizedBox(height: 6),
              Icon(
                selected ? CupertinoIcons.check_mark_circled_solid : CupertinoIcons.circle,
                size: 23,
                color: selected ? colors.accent : colors.tertiaryLabel,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhonePainter extends CustomPainter {
  const _PhonePainter(this.dark, this.style, this.accent);
  final bool dark;
  final GlassStylePref? style;
  final Color accent;
  @override
  void paint(Canvas canvas, Size size) {
    final ink = dark ? const Color(0xffdedee2) : const Color(0xff49494c);
    final fill = dark ? const Color(0xff151516) : const Color(0xfffdfdfd);
    final brush = Paint();
    void bar(double x, double y, double w, double h, Color color, {double radius = 1.2}) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(radius)),
        brush..color = color,
      );
    }

    bar(0, 0, 72, 136, const Color(0xffb6b6bc), radius: 13);
    bar(1, 1, 70, 134, fill, radius: 12);
    final classic = style == GlassStylePref.classic;
    if (style != null) {
      final control = classic ? accent : ink.withValues(alpha: .12);
      bar(7, 11, classic ? 12 : 15, classic ? 6 : 14, control, radius: 7);
      bar(classic ? 53 : 39, 11, classic ? 12 : 26, classic ? 6 : 14, control, radius: 7);
      if (classic) bar(7, 29, 57, 8, ink.withValues(alpha: .08), radius: 4);
      for (final (i, w) in [46.0, 54.0, 37.0, 48.0, 42.0].indexed) {
        bar(10, 46 + i * 10, w, 4, ink.withValues(alpha: .36), radius: 2);
      }
      if (classic) {
        bar(3, 114, 66, 12, ink.withValues(alpha: .08), radius: 4);
      } else {
        bar(6, 113, 43, 15, control, radius: 8);
        bar(52, 113, 14, 15, control, radius: 8);
      }
      return;
    }
    bar(6, 8, 15, 8, accent.withValues(alpha: .3), radius: 4);
    bar(44, 8, 21, 8, accent.withValues(alpha: .55), radius: 4);
    bar(9, 31, 37, 4, ink);
    for (final (i, w) in [51.0, 43.0, 49.0, 31.0].indexed) {
      bar(9, 41 + i * 5, w, 2, ink.withValues(alpha: 0.48));
    }
    for (final (i, w) in [33.0, 46.0, 39.0].indexed) {
      bar(9, 73 + i * 9, 4, 4, accent, radius: 2);
      bar(16, 74 + i * 9, w, 2, ink.withValues(alpha: 0.45));
    }
    bar(8, 117, 56, 10, ink.withValues(alpha: .09), radius: 5);
    bar(24, 130, 24, 2, ink.withValues(alpha: .35));
  }

  @override
  bool shouldRepaint(_PhonePainter old) =>
      dark != old.dark || style != old.style || accent != old.accent;
}

class _FontPage extends StatelessWidget {
  const _FontPage();
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return SettingsPage(context.l10n.fontAndSize, [
      StreamBuilder(
        stream: store.watchFontStep(),
        builder: (_, snap) {
          if (!snap.hasData) return const Center(child: CupertinoActivityIndicator());
          return StreamBuilder(
            stream: store.watchDefaultNoteFont(),
            initialData: NoteFont.inter,
            builder: (_, font) => _SizePreview(
              step: snap.requireData,
              save: store.setFontStep,
              font: font.requireData,
              scales: noteFontScales,
              openFont: () => openSettingsPage(
                context,
                SelectionPage(
                  context.l10n.font,
                  store.watchDefaultNoteFont,
                  font.requireData,
                  {for (final value in NoteFont.values) value: value.localizedLabel(context.l10n)},
                  store.setDefaultNoteFont,
                  footer: context.l10n.appliesToNewNotes,
                ),
              ),
            ),
          );
        },
      ),
    ]);
  }
}

/// Shares the preview with Appearance while keeping the choices local to this note.
class NoteFontSizePage extends StatefulWidget {
  const NoteFontSizePage({
    super.key,
    required this.initialFont,
    required this.initialSize,
    required this.fontStep,
    required this.onChanged,
  });

  final NoteFont initialFont;
  final NoteTextSize initialSize;
  final int fontStep;
  final void Function(NoteFont, NoteTextSize) onChanged;

  @override
  State<NoteFontSizePage> createState() => _NoteFontSizePageState();
}

class _NoteFontSizePageState extends State<NoteFontSizePage> {
  late NoteFont _font = widget.initialFont;
  late NoteTextSize _size = widget.initialSize;

  Future<void> _chooseFont() async {
    final font = await Navigator.of(context).push<NoteFont>(
      CupertinoPageRoute(
        builder: (context) => SettingsPage(context.l10n.font, [
          ChoiceGroup(
            current: _font,
            options: {for (final font in NoteFont.values) font: font.localizedLabel(context.l10n)},
            onChanged: (font) => Navigator.of(context).pop(font),
          ),
        ]),
      ),
    );
    if (!mounted || font == null) return;
    setState(() => _font = font);
    widget.onChanged(_font, _size);
  }

  @override
  Widget build(BuildContext context) => SettingsPage(context.l10n.fontAndSize, [
    _SizePreview(
      step: _size.index,
      save: (step) {
        setState(() => _size = NoteTextSize.values[step]);
        widget.onChanged(_font, _size);
      },
      font: _font,
      openFont: _chooseFont,
      scales: [for (final size in NoteTextSize.values) effectiveNoteScale(size, widget.fontStep)],
    ),
  ]);
}

class _SizePreview extends StatefulWidget {
  const _SizePreview({
    required this.step,
    required this.save,
    required this.font,
    required this.scales,
    required this.openFont,
  });
  final NoteFont font;
  final int step;
  final ValueChanged<int> save;
  final List<double> scales;
  final VoidCallback openFont;
  @override
  State<_SizePreview> createState() => _SizePreviewState();
}

class _SizePreviewState extends State<_SizePreview> {
  int? _drag;
  @override
  Widget build(BuildContext context) {
    final step = _drag ?? widget.step, scale = widget.scales[step];
    final colors = NotesColors.of(context);
    return Column(
      children: [
        InsetGroup(
          children: [
            Container(
              alignment: Alignment.topLeft,
              padding: const EdgeInsets.all(20),
              constraints: const BoxConstraints(minHeight: 268),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.yourNotesWillLookLikeThis,
                    style: NotesText.title1.copyWith(
                      color: colors.label,
                      fontFamily: widget.font.family,
                      fontSize: 28 * scale,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.l10n.dragTheSliderToChangeTheSizeMessage,
                    style: NotesText.body.copyWith(
                      color: colors.label,
                      fontFamily: widget.font.family,
                      fontSize: 17 * scale,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: (MediaQuery.sizeOf(context).height - 580).clamp(0.0, 320.0)),
        InsetGroup(
          children: [
            Semantics(
              container: true,
              button: true,
              child: ListRow(
                title: context.l10n.font,
                value: widget.font.localizedLabel(context.l10n),
                onTap: widget.openFont,
              ),
            ),
          ],
        ),
        InsetGroup(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Text('A', style: NotesText.caption),
                  Expanded(
                    child: Semantics(
                      label: context.l10n.textSize,
                      child: Slider(
                        divisions: widget.scales.length - 1,
                        max: (widget.scales.length - 1).toDouble(),
                        value: step.toDouble(),
                        semanticFormatterCallback: (value) =>
                            context.decimal((17 * widget.scales[value.round()]).round()),
                        onChanged: (v) => setState(() => _drag = v.round()),
                        onChangeEnd: (v) {
                          widget.save(v.round());
                          setState(() => _drag = null);
                        },
                      ),
                    ),
                  ),
                  const Text('A', style: NotesText.title3),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
