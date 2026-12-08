import 'package:flutter/widgets.dart';

enum ColorTab { grid, spectrum, sliders }

const spectrumHues = [
  Color(0xffff0000),
  Color(0xffffff00),
  Color(0xff00ff00),
  Color(0xff00ffff),
  Color(0xff0000ff),
  Color(0xffff00ff),
  Color(0xffff0000),
];
Color spectrumColor(double x, double y) {
  return HSVColor.fromAHSV(
    1,
    (y.clamp(0.0, 1.0) * 360) % 360,
    (x * 2).clamp(0.0, 1.0),
    ((1 - x) * 2).clamp(0.0, 1.0),
  ).toColor();
}

Color gridColor(int col, int row) {
  if (row == 0) return Color.lerp(const Color(0xffffffff), const Color(0xff000000), col / 11)!;
  return HSVColor.fromAHSV(
    1,
    col * 30,
    ((11 - row) / 5).clamp(0.0, 1.0),
    (.24 + row * .115).clamp(0.0, 1.0),
  ).toColor();
}
