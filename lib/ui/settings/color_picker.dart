import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart' show Theme;
import 'package:flutter/services.dart';

import '../../l10n/strings.dart';
import '../../data/preferences.dart';
import '../../data/store.dart';
import '../../theme/tokens.dart';
import '../widgets/glass.dart';
import 'color_values.dart';
import 'color_surface_stub.dart' if (dart.library.js_interop) 'color_surface_web.dart';

Future<void> showAccentPicker(BuildContext context, NotesStore store, AccentColor current) async {
  final chosen = await showCupertinoModalPopup<AccentColor>(
    context: context,
    builder: (_) => _Picker(initial: current),
  );
  if (chosen is AccentPreset) await store.setAccent(chosen);
  if (chosen is CustomAccent) await store.setCustomAccent(chosen.rgb);
}

class _Picker extends StatefulWidget {
  const _Picker({required this.initial});
  final AccentColor initial;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late AccentColor _chosen = widget.initial;
  bool _custom = false;
  ColorTab _tab = ColorTab.grid;
  Color _rgb = const Color(0xffe0a800);
  late final _hex = TextEditingController();
  bool _valid = true;
  static String hex(Color c) =>
      (c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase();
  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _setColor(Color next, {bool updateHex = true}) {
    setState(() {
      _rgb = next;
      _chosen = CustomAccent(next.toARGB32() & 0xffffff);
      _valid = true;
      if (updateHex) _hex.text = hex(next);
    });
  }

  Widget _presetRow(Brightness brightness, List<AccentPreset> presets, {bool custom = false}) {
    return Row(
      children: [
        for (final preset in presets)
          Expanded(
            child: _Swatch(
              color: preset.on(brightness),
              label: preset.localizedLabel(context.l10n),
              selected: _chosen == preset,
              onTap: () => setState(() => _chosen = preset),
            ),
          ),
        if (custom)
          Expanded(
            child: _Swatch(
              color: _chosen.on(brightness),
              label: context.l10n.customColor,
              selected: _chosen is CustomAccent || _chosen == AccentPreset.teal,
              onTap: () => _openCustom(brightness),
              custom: true,
            ),
          ),
      ],
    );
  }

  void _openCustom(Brightness brightness) {
    _custom = true;
    _setColor(_chosen.on(brightness));
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final brightness = Theme.of(context).brightness;
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height - inset - 48),
        decoration: BoxDecoration(
          color: colors.cell,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
            child: DefaultTextStyle(
              style: NotesText.body.copyWith(color: colors.label),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      GlassIconButton(
                        icon: CupertinoIcons.xmark,
                        label: context.l10n.cancel,
                        onPressed: () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: Text(
                          _custom ? context.l10n.colors : context.l10n.colorTheme,
                          textAlign: TextAlign.center,
                          style: NotesText.headline,
                        ),
                      ),
                      GlassIconButton(
                        icon: CupertinoIcons.checkmark,
                        label: context.l10n.done,
                        filled: true,
                        onPressed: _valid ? () => Navigator.pop(context, _chosen) : null,
                      ),
                    ],
                  ),
                  if (!_custom) ...[
                    const SizedBox(height: 12),
                    _presetRow(brightness, const [
                      AccentPreset.yellow,
                      AccentPreset.orange,
                      AccentPreset.green,
                      AccentPreset.cyan,
                      AccentPreset.blue,
                    ]),
                    const SizedBox(height: 8),
                    _presetRow(brightness, const [
                      AccentPreset.indigo,
                      AccentPreset.purple,
                      AccentPreset.pink,
                      AccentPreset.red,
                    ], custom: true),
                  ] else ...[
                    SizedBox(
                      width: double.infinity,
                      child: CupertinoSlidingSegmentedControl<ColorTab>(
                        groupValue: _tab,
                        children: {
                          ColorTab.grid: Text(context.l10n.grid),
                          ColorTab.spectrum: Text(context.l10n.spectrum),
                          ColorTab.sliders: Text(context.l10n.sliders),
                        },
                        onValueChanged: (v) {
                          if (v != null) {
                            setState(() {
                              _tab = v;
                              _valid = true;
                              _hex.text = hex(_rgb);
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (kIsWeb)
                      BrowserColorSurface(
                        key: ValueKey(_tab),
                        tab: _tab,
                        color: _rgb,
                        onChanged: (next) {
                          _rgb = next;
                          _chosen = CustomAccent(next.toARGB32() & 0xffffff);
                        },
                        onValid: (valid) {
                          if (_valid != valid) setState(() => _valid = valid);
                        },
                      )
                    else ...[
                      if (_tab == ColorTab.sliders)
                        _sliders(colors)
                      else
                        _ColorField(
                          grid: _tab == ColorTab.grid,
                          color: _rgb,
                          onSelected: _setColor,
                        ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: _rgb,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: colors.separator),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '#${hex(_rgb)}',
                            style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sliders(NotesColors colors) {
    final channels = [(_rgb.r * 255).round(), (_rgb.g * 255).round(), (_rgb.b * 255).round()];
    return Column(
      children: [
        for (final (i, name) in [context.l10n.red, context.l10n.green, context.l10n.blue].indexed)
          Row(
            children: [
              SizedBox(width: 52, child: Text(name)),
              Expanded(
                child: CupertinoSlider(
                  min: 0,
                  max: 255,
                  value: channels[i].toDouble(),
                  activeColor: [
                    const Color(0xffef4134),
                    const Color(0xff32b562),
                    const Color(0xff3885ff),
                  ][i],
                  onChanged: (v) {
                    final next = [...channels]..[i] = v.round();
                    _setColor(Color.fromARGB(255, next[0], next[1], next[2]));
                  },
                ),
              ),
              SizedBox(
                width: 34,
                child: Text(context.decimal(channels[i]), textAlign: TextAlign.end),
              ),
            ],
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            SizedBox(width: 52, child: Text(context.l10n.hex)),
            Expanded(
              child: CupertinoTextField(
                controller: _hex,
                placeholder: 'RRGGBB',
                style: NotesText.body.copyWith(color: colors.label),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp('[a-fA-F0-9#]')),
                  LengthLimitingTextInputFormatter(7),
                ],
                onChanged: (raw) {
                  final s = raw.replaceFirst(RegExp('^#'), '');
                  final rgb = int.tryParse(s, radix: 16);
                  if (s.length == 6 && rgb != null) {
                    _setColor(Color(0xff000000 | rgb), updateHex: false);
                  } else {
                    setState(() => _valid = false);
                  }
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
    this.custom = false,
  });
  final Color color;
  final String label;
  final bool selected, custom;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    selected: selected,
    excludeSemantics: true,
    onTap: onTap,
    child: CupertinoButton(
      padding: const EdgeInsets.all(7),
      onPressed: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          gradient: custom ? const SweepGradient(colors: spectrumHues) : null,
        ),
        child: Icon(
          custom
              ? CupertinoIcons.add
              : selected
              ? CupertinoIcons.check_mark
              : null,
          size: 20,
          color: const Color(0xffffffff),
        ),
      ),
    ),
  );
}

class _ColorField extends StatelessWidget {
  const _ColorField({required this.grid, required this.color, required this.onSelected});
  final bool grid;
  final Color color;
  final ValueChanged<Color> onSelected;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      final w = constraints.maxWidth, h = (w * .8).clamp(160.0, 260.0);
      void pick(Offset point) {
        final x = (point.dx / w).clamp(0.0, 1.0), y = (point.dy / h).clamp(0.0, 1.0);
        onSelected(
          grid
              ? gridColor((x * 12).floor().clamp(0, 11), (y * 10).floor().clamp(0, 9))
              : spectrumColor(x, y),
        );
      }

      final hsv = HSVColor.fromColor(color);
      final x = hsv.value < 1 ? 1 - hsv.value / 2 : hsv.saturation / 2;
      return Semantics(
        label: grid ? context.l10n.colorGrid : context.l10n.colorSpectrum,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanDown: (e) => pick(e.localPosition),
          onPanUpdate: (e) => pick(e.localPosition),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: h,
              width: w,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(child: CustomPaint(painter: _FieldPainter(grid))),
                  ),
                  if (!grid)
                    Positioned(
                      left: (w * x - 9).clamp(0, w - 18),
                      top: (h * hsv.hue / 360 - 9).clamp(0, h - 18),
                      child: IgnorePointer(
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: const Color(0xffffffff), width: 2),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _FieldPainter extends CustomPainter {
  const _FieldPainter(this.grid);
  final bool grid;
  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size, brush = Paint();
    if (grid) {
      for (var r = 0; r < 10; r++) {
        for (var c = 0; c < 12; c++) {
          canvas.drawRect(
            Rect.fromLTRB(
              size.width * c / 12,
              size.height * r / 10,
              size.width * (c + 1) / 12 + .5,
              size.height * (r + 1) / 10 + .5,
            ),
            brush..color = gridColor(c, r),
          );
        }
      }
    } else {
      canvas.drawRect(
        area,
        brush
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: spectrumHues,
          ).createShader(area),
      );
      canvas.drawRect(
        area,
        brush
          ..shader = const LinearGradient(
            colors: [Color(0xffffffff), Color(0x00ffffff), Color(0xff000000)],
          ).createShader(area),
      );
    }
  }

  @override
  bool shouldRepaint(_FieldPainter old) => old.grid != grid;
}
