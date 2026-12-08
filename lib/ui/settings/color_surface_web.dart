import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import 'color_values.dart';

String _css(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// A composited DOM surface keeps a picker drag off CanvasKit's render loop.
class BrowserColorSurface extends StatelessWidget {
  const BrowserColorSurface({
    super.key,
    required this.tab,
    required this.color,
    required this.onChanged,
    required this.onValid,
  });
  final ColorTab tab;
  final Color color;
  final ValueChanged<Color> onChanged;
  final ValueChanged<bool> onValid;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final strings = context.l10n;
    final direction = Directionality.of(context).name;
    return LayoutBuilder(
      builder: (_, constraints) {
        final fieldHeight = tab == ColorTab.sliders
            ? 198.0
            : (constraints.maxWidth * .8).clamp(160.0, 260.0);
        return SizedBox(
          height: fieldHeight + 64,
          child: HtmlElementView.fromTagName(
            tagName: 'div',
            onElementCreated: (element) {
              _mount(element as web.HTMLDivElement, colors, strings, direction);
            },
          ),
        );
      },
    );
  }

  void _mount(
    web.HTMLDivElement root,
    NotesColors colors,
    AppLocalizations strings,
    String direction,
  ) {
    var rgb = color;
    root.dir = direction;
    root.style.cssText =
        'width:100%;height:100%;display:flex;flex-direction:column;contain:layout paint;transform:translateZ(0);font:16px Inter,system-ui,sans-serif;color:${_css(colors.label)}';
    // The canvas behind this surface also listens for pointer movement. Only the
    // picker handles a drag inside it.
    final stopPointer = ((web.Event event) => event.stopPropagation()).toJS;
    for (final type in ['pointerdown', 'pointermove', 'pointerup', 'pointercancel']) {
      root.addEventListener(type, stopPointer);
    }
    final field = web.HTMLDivElement()
      ..dir = tab == ColorTab.sliders ? direction : 'ltr'
      ..style.cssText = 'flex:1;min-height:0;width:100%;position:relative';
    final footer = web.HTMLDivElement()
      ..style.cssText = 'display:flex;align-items:center;gap:12px;margin-top:12px;font-size:14px';
    final chip = web.HTMLDivElement()
      ..style.cssText =
          'width:52px;height:52px;border-radius:12px;box-sizing:border-box;border:1px solid #8885';
    final label = web.HTMLSpanElement();
    footer
      ..append(chip)
      ..append(label);
    root
      ..append(field)
      ..append(footer);
    void update(Color next) {
      rgb = next;
      final css = _css(next);
      chip.style.backgroundColor = css;
      label.textContent = css;
      onChanged(next);
    }

    update(rgb);
    if (tab == ColorTab.sliders) {
      final values = [(rgb.r * 255).round(), (rgb.g * 255).round(), (rgb.b * 255).round()];
      final hex = web.HTMLInputElement()
        ..type = 'text'
        ..dir = 'ltr'
        ..maxLength = 7
        ..value = _css(rgb).substring(1);
      final ranges = <web.HTMLInputElement>[], numbers = <web.HTMLSpanElement>[];
      void refresh() {
        for (var i = 0; i < 3; i++) {
          ranges[i].value = '${values[i]}';
          numbers[i].textContent = strings.decimal(values[i]);
        }
      }

      for (final (i, name) in [strings.red, strings.green, strings.blue].indexed) {
        final row = web.HTMLLabelElement()
          ..style.cssText = 'display:flex;height:46px;gap:10px;align-items:center';
        final title = web.HTMLSpanElement()
          ..style.cssText = 'min-width:46px;max-width:80px;overflow-wrap:anywhere'
          ..textContent = name;
        final range = web.HTMLInputElement()
          ..type = 'range'
          ..min = '0'
          ..max = '255'
          ..setAttribute('aria-label', name);
        range.style.cssText =
            'flex:1;min-width:0;accent-color:${['#ed443b', '#36b765', '#2686ee'][i]}';
        final number = web.HTMLSpanElement()
          ..style.cssText = 'width:32px;text-align:end;font-variant-numeric:tabular-nums';
        ranges.add(range);
        numbers.add(number);
        range.oninput = ((web.Event e) {
          values[i] = int.parse(range.value);
          update(Color.fromARGB(255, values[0], values[1], values[2]));
          hex.value = _css(rgb).substring(1);
          number.textContent = strings.decimal(values[i]);
          onValid(true);
        }).toJS;
        row
          ..append(title)
          ..append(range)
          ..append(number);
        field.append(row);
      }
      refresh();
      final row = web.HTMLLabelElement()
        ..style.cssText = 'display:flex;align-items:center;gap:10px;height:52px';
      final title = web.HTMLSpanElement()
        ..style.cssText = 'min-width:46px;max-width:80px;overflow-wrap:anywhere'
        ..textContent = strings.hex;
      hex.style.cssText =
          'flex:1;min-width:0;font:inherit;padding:7px 10px;border:1px solid #8886;border-radius:8px;background:${_css(colors.cell)};color:inherit';
      hex.oninput = ((web.Event e) {
        final raw = hex.value.replaceFirst(RegExp('^#'), '');
        final valid = RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw);
        onValid(valid);
        if (!valid) return;
        final n = int.parse(raw, radix: 16);
        values[0] = n >> 16;
        values[1] = n >> 8 & 255;
        values[2] = n & 255;
        update(Color(0xff000000 | n));
        refresh();
      }).toJS;
      row
        ..append(title)
        ..append(hex);
      field.append(row);
      return;
    }
    final grid = tab == ColorTab.grid;
    field.style.cssText +=
        ';overflow:hidden;border-radius:12px;touch-action:none;user-select:none;cursor:crosshair';
    field.setAttribute('aria-label', grid ? strings.colorGrid : strings.colorSpectrum);
    if (grid) {
      field.style.cssText +=
          ';display:grid;grid-template-columns:repeat(12,1fr);grid-template-rows:repeat(10,1fr)';
      for (var y = 0; y < 10; y++) {
        for (var x = 0; x < 12; x++) {
          field.append(web.HTMLDivElement()..style.backgroundColor = _css(gridColor(x, y)));
        }
      }
    } else {
      field.style.background =
          'linear-gradient(to right,#fff,transparent 50%,#000),linear-gradient(to bottom,${spectrumHues.map(_css).join(',')})';
    }
    final marker = web.HTMLDivElement()
      ..style.cssText =
          'position:absolute;left:0;top:0;width:18px;height:18px;border:2px solid white;border-radius:50%;box-sizing:border-box;box-shadow:0 0 0 1px #0004;pointer-events:none;will-change:transform';
    field.append(marker);
    final hsv = HSVColor.fromColor(rgb);
    void mark(double x, double y) {
      marker.style.left = '${x * 100}%';
      marker.style.top = '${y * 100}%';
      marker.style.transform = 'translate(-50%,-50%)';
    }

    if (grid) {
      marker.style.visibility = 'hidden';
    } else {
      mark(hsv.value < 1 ? 1 - hsv.value / 2 : hsv.saturation / 2, hsv.hue / 360);
    }
    late web.DOMRect rect;
    void pick(web.PointerEvent event) {
      final x = ((event.clientX - rect.left) / rect.width).clamp(0.0, 1.0),
          y = ((event.clientY - rect.top) / rect.height).clamp(0.0, 1.0);
      if (grid) {
        final col = (x * 12).floor().clamp(0, 11), row = (y * 10).floor().clamp(0, 9);
        update(gridColor(col, row));
        mark((col + .5) / 12, (row + .5) / 10);
      } else {
        update(spectrumColor(x, y));
        mark(x, y);
      }
      marker.style.visibility = 'visible';
    }

    field.onpointerdown = ((web.PointerEvent e) {
      rect = field.getBoundingClientRect();
      field.setPointerCapture(e.pointerId);
      pick(e);
    }).toJS;
    field.onpointermove = ((web.PointerEvent e) {
      if (field.hasPointerCapture(e.pointerId)) pick(e);
    }).toJS;
  }
}
