import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_toolbar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<List<int>> mount(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.reset);
    final dismissed = <int>[];
    final editor = EditorState(
      document: Document.blank()..insert([0], [paragraphNode(text: 'hello')]),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: notesTheme(Brightness.light),
        builder: (_, child) => lg.GlassFrostedScope(chrome: true, overlays: true, child: child!),
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Align(
            alignment: Alignment.bottomCenter,
            child: KeyboardToolbar(
              editor: editor,
              onDismiss: () => dismissed.add(1),
              onAttach: (_) {},
              onChecklistAction: (_) {},
            ),
          ),
        ),
      ),
    );
    editor.selection = Selection.collapsed(Position(path: [0], offset: 2));
    await tester.pumpAndSettle();
    return dismissed;
  }

  testWidgets('closing the keyboard ends editing', (tester) async {
    final dismissed = await mount(tester);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    expect(dismissed, hasLength(1));
  });

  testWidgets('the Format panel keeps editing while the keyboard is hidden', (tester) async {
    final dismissed = await mount(tester);
    await tester.tap(find.text('Aa'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    expect(dismissed, isEmpty);
    expect(find.text('Format'), findsOneWidget);
  });
}
