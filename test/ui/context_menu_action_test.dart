import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';

/// Opens a page with one note row whose menu has a Pin Note action.
Future<void> _openNotes(WidgetTester tester, VoidCallback onPin) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: notesTheme(Brightness.light),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: Center(
                  child: lg.GlassContextMenu(
                    actions: [
                      lg.GlassContextMenuAction(onPressed: onPin, child: const Text('Pin Note')),
                    ],
                    child: const SizedBox(width: 200, height: 60, child: Text('Trail note')),
                  ),
                ),
              ),
            ),
          ),
          child: const Text('All Notes'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('All Notes'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a tap on a context menu action runs it once and keeps the page', (tester) async {
    var pins = 0;
    await _openNotes(tester, () => pins++);

    final press = await tester.startGesture(tester.getCenter(find.text('Trail note')));
    await tester.pump(const Duration(milliseconds: 800));
    await press.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin Note'));
    await tester.pumpAndSettle();

    expect(pins, 1);
    expect(find.text('Trail note'), findsOneWidget);
    expect(find.text('All Notes'), findsNothing);
  });

  testWidgets('a hold can slide to an action and release there', (tester) async {
    var pins = 0;
    await _openNotes(tester, () => pins++);

    final press = await tester.startGesture(tester.getCenter(find.text('Trail note')));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 600));
    await press.moveTo(tester.getCenter(find.text('Pin Note')));
    await tester.pump();
    await press.up();
    await tester.pumpAndSettle();

    expect(pins, 1);
    expect(find.text('Pin Note'), findsNothing);
    expect(find.text('Trail note'), findsOneWidget);
  });

  testWidgets('a hold released in place leaves the menu open', (tester) async {
    var pins = 0;
    await _openNotes(tester, () => pins++);

    final press = await tester.startGesture(tester.getCenter(find.text('Trail note')));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 600));
    await press.moveBy(const Offset(3, 3));
    await press.up();
    await tester.pumpAndSettle();

    expect(pins, 0);
    expect(find.text('Pin Note'), findsOneWidget);
  });
}
