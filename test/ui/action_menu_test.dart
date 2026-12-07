import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/widgets/action_menu.dart';
import 'package:raynotes/ui/widgets/dialogs.dart';

void main() {
  testWidgets('the highlight fills the row below a taller menu header', (tester) async {
    String? selected;
    var pageBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: notesTheme(Brightness.light),
        builder: (context, child) =>
            lg.GlassAccessibilityScope(reduceTransparency: true, child: child!),
        home: Builder(
          builder: (context) {
            pageBuilds++;
            return Align(
              alignment: Alignment.topRight,
              child: ActionMenu(
                header: const [MenuAction('Pin', 'Pin', icon: CupertinoIcons.pin)],
                actions: const [
                  MenuAction(
                    'Sort',
                    'Sort By',
                    icon: CupertinoIcons.arrow_up_arrow_down,
                    subtitle: 'Date Edited',
                  ),
                  MenuAction('Settings', 'Settings', icon: CupertinoIcons.gear),
                ],
                onSelected: (value) => selected = value,
                builder: (context, open) => GestureDetector(
                  onTap: open,
                  child: const SizedBox(width: 44, height: 44, child: Text('More')),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(pageBuilds, 1);
    expect(find.byType(lg.GlassContainer), findsNothing);

    final row = find.byWidgetPredicate(
      (widget) => widget is lg.GlassMenuItem && widget.title == 'Sort By',
    );
    final fill = find.descendant(of: row, matching: find.byType(AnimatedContainer));
    final platter = find.byWidgetPredicate((widget) => widget is SizedBox && widget.width == 250);
    final held = await tester.startGesture(tester.getCenter(find.text('Sort By')));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();

    final decoration = tester.widget<AnimatedContainer>(fill).decoration! as BoxDecoration;
    final rowBounds = tester.getRect(row);
    final platterBounds = tester.getRect(platter.first);
    expect(decoration.color, const Color(0x14000000));
    expect(decoration.borderRadius, BorderRadius.circular(22));
    expect(tester.getRect(fill), rowBounds);
    expect(rowBounds.left - platterBounds.left, closeTo(8, 0.01));
    expect(platterBounds.right - rowBounds.right, closeTo(8, 0.01));

    await held.up();
    await tester.pumpAndSettle();
    expect(selected, 'Sort');
    expect(pageBuilds, 1);
  });
}
