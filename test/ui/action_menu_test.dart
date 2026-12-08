import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/widgets/action_menu.dart';
import 'package:raynotes/ui/widgets/dialogs.dart';

void main() {
  testWidgets('Back closes the anchored platter and leaves its page in place', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: notesTheme(Brightness.light),
        builder: (context, child) =>
            lg.GlassAccessibilityScope(reduceTransparency: true, child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => Scaffold(
                    body: Align(
                      alignment: Alignment.topRight,
                      child: ActionMenu(
                        actions: const [MenuAction('Sort', 'Sort By')],
                        onSelected: (_) {},
                        builder: (context, open) =>
                            TextButton(onPressed: open, child: const Text('More')),
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('Folders'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Folders'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Sort By'), findsOneWidget);
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Sort By'), findsNothing);
    expect(find.text('More'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Folders'), findsOneWidget);
    expect(find.text('More'), findsNothing);
  });

  testWidgets('full-width action rows keep their highlight inside the platter', (tester) async {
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
    final lastRow = find.byWidgetPredicate(
      (widget) => widget is lg.GlassMenuItem && widget.title == 'Settings',
    );
    final fill = find.descendant(of: row, matching: find.byType(AnimatedContainer));
    final platter = find.byWidgetPredicate((widget) => widget is SizedBox && widget.width == 250);
    final rowBounds = tester.getRect(row);
    final platterBounds = tester.getRect(platter.first);
    final lastBounds = tester.getRect(lastRow);
    final held = await tester.startGesture(Offset(rowBounds.left + 2, rowBounds.center.dy));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();

    final decoration = tester.widget<AnimatedContainer>(fill).decoration! as ShapeDecoration;
    final highlight = find.descendant(of: fill, matching: find.byType(DecoratedBox));
    final highlightBounds = tester.getRect(highlight);
    expect(decoration.color, const Color(0x14000000));
    expect(
      decoration.shape,
      const RoundedSuperellipseBorder(borderRadius: BorderRadius.all(Radius.circular(22))),
    );
    expect(rowBounds.left, closeTo(platterBounds.left, 0.01));
    expect(rowBounds.right, closeTo(platterBounds.right, 0.01));
    expect(highlightBounds.left - rowBounds.left, closeTo(8, 0.01));
    expect(rowBounds.right - highlightBounds.right, closeTo(8, 0.01));
    expect(lastBounds.top, closeTo(rowBounds.bottom, 0.01));
    expect(platterBounds.bottom - lastBounds.bottom, closeTo(8, 0.01));

    await held.up();
    await tester.pumpAndSettle();
    expect(selected, 'Sort');
    expect(pageBuilds, 1);
  });
}
