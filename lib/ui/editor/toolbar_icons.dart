import 'package:flutter/widgets.dart';

/// Bold line glyphs for the keyboard toolbar, drawn to match the reference
/// accessory bar: 26-point box, 2.2-point strokes, round caps.
enum ToolbarGlyph { checklist, table, bulletList }

class ToolbarIcon extends StatelessWidget {
  const ToolbarIcon(this.glyph, {super.key, required this.color});

  static const size = 26.0;

  final ToolbarGlyph glyph;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size.square(size), painter: _GlyphPainter(glyph, color));
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color);

  final ToolbarGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / ToolbarIcon.size);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;
    switch (glyph) {
      case ToolbarGlyph.checklist:
        // The tick is cut out of the dot, so it shows the bar in both themes.
        canvas.saveLayer(const Rect.fromLTWH(0, 0, 12, 13), Paint());
        canvas.drawCircle(const Offset(5.5, 7.5), 4, fill);
        final tick = Path()
          ..moveTo(3.7, 7.6)
          ..lineTo(5.1, 9)
          ..lineTo(7.4, 6.1);
        canvas.drawPath(
          tick,
          Paint()
            ..blendMode = BlendMode.clear
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.restore();
        canvas.drawCircle(const Offset(5.5, 18.5), 3.3, stroke..strokeWidth = 1.8);
        stroke.strokeWidth = 2.2;
        canvas.drawLine(const Offset(12.5, 7.5), const Offset(24, 7.5), stroke);
        canvas.drawLine(const Offset(12.5, 18.5), const Offset(24, 18.5), stroke);
      case ToolbarGlyph.table:
        stroke.strokeWidth = 2;
        canvas.drawRRect(RRect.fromLTRBR(2.5, 4.5, 23.5, 21.5, const Radius.circular(3)), stroke);
        canvas.drawLine(const Offset(2.5, 10), const Offset(23.5, 10), stroke);
        canvas.drawLine(const Offset(2.5, 15.8), const Offset(23.5, 15.8), stroke);
        canvas.drawLine(const Offset(13, 10), const Offset(13, 21.5), stroke);
      case ToolbarGlyph.bulletList:
        for (final y in const [6.5, 13.0, 19.5]) {
          canvas.drawCircle(Offset(4, y), 1.8, fill);
          canvas.drawLine(Offset(9.5, y), Offset(23.5, y), stroke);
        }
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

/// Thickens a thin outline icon font glyph so it sits with the bold glyphs.
class HeavyIcon extends StatelessWidget {
  const HeavyIcon(this.icon, {super.key, required this.color, this.size = 25});

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Icon(
    icon,
    size: size,
    color: color,
    shadows: [
      for (final offset in const [
        Offset(0.45, 0),
        Offset(-0.45, 0),
        Offset(0, 0.45),
        Offset(0, -0.45),
      ])
        Shadow(color: color, offset: offset),
    ],
  );
}
