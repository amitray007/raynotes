import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_toolbar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Aa opens the Format panel, applies a style, and closes', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final editor = EditorState(
      document: Document.blank()..insert([0], [paragraphNode(text: 'hello')]),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: notesTheme(Brightness.light),
        builder: (_, child) => lg.GlassFrostedScope(chrome: true, overlays: true, child: child!),
        home: Scaffold(
          body: Stack(
            children: [
              AppFlowyEditor(editorState: editor),
              Positioned(
                bottom: 6,
                left: 0,
                right: 0,
                child: KeyboardToolbar(
                  editor: editor,
                  onDismiss: () {},
                  onAttach: (_) {},
                  onChecklistAction: (_) {},
                ),
              ),
            ],
          ),
        ),
      ),
    );
    editor.selection = Selection.collapsed(Position(path: [0], offset: 2));
    await tester.pumpAndSettle();

    expect(find.text('Format'), findsNothing);
    await tester.tap(find.text('Aa'));
    await tester.pumpAndSettle();
    expect(find.text('Format'), findsOneWidget);

    await tester.tap(find.text('Heading'));
    await tester.pumpAndSettle();
    final node = editor.getNodeAtPath([0])!;
    expect(node.type, HeadingBlockKeys.type);
    expect(node.attributes[HeadingBlockKeys.level], 2);
    expect(find.text('Format'), findsOneWidget, reason: 'the panel stays open after a style');

    await tester.tap(find.bySemanticsLabel('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Format'), findsNothing);
    expect(find.text('Aa'), findsOneWidget);
  });
}
