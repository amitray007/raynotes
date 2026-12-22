import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/l10n/delegates.dart';
import 'package:raynotes/l10n/strings.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_commands.dart';
import 'package:raynotes/ui/editor/editor_toolbar.dart';

Future<EditorState> _mount(
  WidgetTester tester, {
  double keyboard = 0,
  double width = 390,
  int lines = 1,
  Locale locale = const Locale('en'),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.reset);
  final editor = EditorState(
    document: Document.blank()
      ..insert([0], [for (var i = 0; i < lines; i++) paragraphNode(text: 'hello')]),
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: notesTheme(Brightness.light),
      locale: locale,
      localizationsDelegates: localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (_, child) => lg.GlassFrostedScope(chrome: true, overlays: true, child: child!),
      home: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            AppFlowyEditor(editorState: editor),
            Builder(
              builder: (context) => Positioned(
                bottom: MediaQuery.viewInsetsOf(context).bottom + 6,
                left: NotesMetrics.gutter / 2,
                right: NotesMetrics.gutter / 2,
                child: KeyboardToolbar(
                  editor: editor,
                  onDismiss: () {},
                  onAttach: (_) {},
                  onChecklistAction: (_) {},
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  editor.selection = Selection.collapsed(Position(path: [0], offset: 2));
  await tester.pumpAndSettle();
  return editor;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Format keeps the caret line above the panel', (tester) async {
    final editor = await _mount(tester, keyboard: 300, lines: 60);
    // Low on the page, just above the toolbar.
    editor.selection = Selection.collapsed(Position(path: [12], offset: 1));
    await tester.pumpAndSettle();
    double caretBottom() => editor.selectionRects().last.bottom;

    await tester.tap(find.text('Aa'));
    await tester.pumpAndSettle();
    double panelTop() => tester.getTopLeft(find.text('Format')).dy - 24;
    expect(caretBottom(), lessThan(panelTop()));

    // Typing further down keeps following the caret.
    editor.selection = Selection.collapsed(Position(path: [30], offset: 1));
    await tester.pumpAndSettle();
    expect(caretBottom(), lessThan(panelTop()));

    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pumpAndSettle();
    expect(editor.autoScrollBottomInset, 0);
  });

  for (final (language, width) in [('en', 360.0), ('de', 360.0), ('ru', 360.0), ('ru', 320.0)]) {
    testWidgets('Format fits all five $language labels at $width dp', (tester) async {
      final editor = await _mount(tester, keyboard: 300, width: width, locale: Locale(language));
      final aa = find.text('Aa');
      final strings = AppLocalizations.of(tester.element(aa))!;
      expect(strings.localeName, language);
      await tester.tap(aa);
      await tester.pumpAndSettle();

      final title = find.text(strings.title);
      final row = find.ancestor(of: title, matching: find.byType(Row)).first;
      final bounds = tester.getRect(row);
      expect(bounds.height, 40);
      for (final style in BlockStyle.values) {
        final label = find.text(style.label(strings));
        expect(label.hitTestable(), findsOneWidget);
        final rect = tester.getRect(label);
        expect(bounds.contains(rect.topLeft), isTrue, reason: style.name);
        expect(bounds.contains(rect.bottomRight), isTrue, reason: style.name);
      }

      for (final style in [BlockStyle.body, BlockStyle.monostyled]) {
        final label = find.text(style.label(strings));
        await tester.tap(label);
        await tester.pumpAndSettle();
        expect(blockStyleOf(editor.getNodeAtPath([0])), style);
        final pill = find.ancestor(of: label, matching: find.byType(DecoratedBox)).first;
        final pillRect = tester.getRect(pill);
        final decoration = tester.widget<DecoratedBox>(pill).decoration as ShapeDecoration;
        expect(decoration.color, NotesColors.of(tester.element(label)).accent);
        expect(pillRect.left, greaterThan(bounds.left));
        expect(pillRect.right, lessThan(bounds.right));
        expect(pillRect.center.dx, closeTo(tester.getCenter(label).dx, 0.01));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      editor.dispose();
    });
  }

  testWidgets('without a soft keyboard, Format opens above the toolbar', (tester) async {
    final editor = await _mount(tester);
    final aa = find.text('Aa');
    final format = find.text('Format');
    final toolbarPosition = tester.getCenter(aa);
    expect(format, findsNothing);
    await tester.tap(aa);
    await tester.pumpAndSettle();
    expect(format, findsOneWidget);
    expect(tester.getCenter(aa), toolbarPosition);
    expect(tester.getBottomRight(format).dy, lessThan(tester.getTopLeft(aa).dy));

    await tester.tap(find.text('Heading'));
    await tester.pumpAndSettle();
    final node = editor.getNodeAtPath([0])!;
    expect(node.type, HeadingBlockKeys.type);
    expect(node.attributes[HeadingBlockKeys.level], 2);
    expect(format, findsOneWidget);

    await tester.tap(aa);
    await tester.pumpAndSettle();
    expect(format, findsNothing);
    expect(aa, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    editor.dispose();
  });

  testWidgets('Format replaces the toolbar and preserves the active Android IME', (tester) async {
    final editor = await _mount(tester, keyboard: 480);
    final input = tester.testTextInput;
    final aa = find.text('Aa');
    final format = find.text('Format');
    final toolbar = find.byType(KeyboardToolbar);
    final toolbarBottom = tester.getBottomRight(toolbar).dy;
    final caret = editor.selection;
    const connectionCalls = [
      'TextInput.clearClient',
      'TextInput.hide',
      'TextInput.setClient',
      'TextInput.setEditingState',
      'TextInput.show',
    ];

    expect(input.hasAnyClients, isTrue);
    expect(input.isVisible, isTrue);
    input.log.clear();
    await tester.tap(aa);
    await tester.pumpAndSettle();
    expect(format, findsOneWidget);
    expect(aa, findsNothing);
    expect(tester.getBottomRight(toolbar).dy, toolbarBottom);
    expect(editor.selection, caret);
    expect(input.log.map((call) => call.method), isNot(anyElement(isIn(connectionCalls))));

    // The editor adds one leading space to its platform input buffer.
    input.updateEditingValue(
      const TextEditingValue(
        text: ' heXllo',
        selection: TextSelection.collapsed(offset: 4),
        composing: TextRange(start: 3, end: 4),
      ),
    );
    await tester.pumpAndSettle();
    expect(editor.getNodeAtPath([0])!.delta!.toPlainText(), 'heXllo');
    expect(format, findsOneWidget);

    final quote = find.bySemanticsLabel('Block Quote');
    expect(quote.hitTestable(), findsNothing);
    await tester.drag(format, const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(quote.hitTestable(), findsOneWidget);

    final close = find.bySemanticsLabel('Close');
    await tester.drag(quote, const Offset(0, 100));
    await tester.pumpAndSettle();
    final caretAfterTyping = editor.selection;
    input.log.clear();
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(format, findsNothing);
    expect(aa, findsOneWidget);
    expect(tester.getBottomRight(toolbar).dy, toolbarBottom);
    expect(editor.selection, caretAfterTyping);
    expect(input.hasAnyClients, isTrue);
    expect(input.isVisible, isTrue);
    expect(input.log.map((call) => call.method), isNot(anyElement(isIn(connectionCalls))));
    await tester.pumpWidget(const SizedBox.shrink());
    editor.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
