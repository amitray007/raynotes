import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_toolbar.dart';

Future<EditorState> _mount(WidgetTester tester, {double keyboard = 0}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  addTearDown(tester.view.reset);
  final editor = EditorState(
    document: Document.blank()..insert([0], [paragraphNode(text: 'hello')]),
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: notesTheme(Brightness.light),
      builder: (_, child) => lg.GlassFrostedScope(chrome: true, overlays: true, child: child!),
      home: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            AppFlowyEditor(editorState: editor),
            Builder(
              builder: (context) => Positioned(
                bottom: MediaQuery.viewInsetsOf(context).bottom + 6,
                left: 0,
                right: 0,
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
