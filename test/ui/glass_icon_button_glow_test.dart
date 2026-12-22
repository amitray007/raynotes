import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';

Future<double?> _buttonGlowRadius(WidgetTester tester, lg.GlassIconButton button) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: notesTheme(Brightness.light),
      home: Scaffold(body: Center(child: button)),
    ),
  );
  return tester.widget<lg.GlassButton>(find.byType(lg.GlassButton)).glowRadius;
}

void main() {
  testWidgets('icon buttons keep the press glow within the button', (tester) async {
    final native = await _buttonGlowRadius(
      tester,
      lg.GlassIconButton(icon: const Icon(CupertinoIcons.back), onPressed: () {}),
    );
    expect(native, isNull);

    final custom = await _buttonGlowRadius(
      tester,
      lg.GlassIconButton(
        icon: const Icon(CupertinoIcons.back),
        onPressed: () {},
        size: 44,
        glowRadius: 22,
      ),
    );
    expect(custom, 0.5);
  });
}
