import 'package:flutter/widgets.dart';

import 'color_values.dart';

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
  Widget build(BuildContext context) => throw UnsupportedError('Browser color surface');
}
