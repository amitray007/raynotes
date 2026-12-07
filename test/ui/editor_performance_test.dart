import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('opening and typing keep unrelated editor blocks out of the build', (tester) async {
    final nodes = List.generate(100, (index) => paragraphNode(text: 'Paragraph $index'));
    final editor = EditorState(
      document: Document(root: pageNode(children: nodes)),
    );
    final scroll = EditorScrollController(editorState: editor, cacheExtent: 0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppFlowyEditor(editorState: editor, editorScrollController: scroll),
        ),
      ),
    );
    await tester.pump();
    expect(nodes.first.key.currentContext, isNotNull);
    expect(nodes.last.key.currentContext, isNull);

    final active = nodes[1];
    editor.selection = Selection.collapsed(Position(path: [1]));
    await tester.pump();
    await tester.pump();
    final rebuilt = Set<Node>.identity();
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final widget = element.widget;
      switch (widget) {
        case BlockSelectionArea():
          rebuilt.add(widget.node);
        case ParagraphBlockComponentWidget():
          rebuilt.add(widget.node);
      }
      previous?.call(element, builtOnce);
    };
    try {
      await editor.apply(
        editor.transaction
          ..insertText(active, 0, 'x')
          ..afterSelection = Selection.collapsed(Position(path: [1], offset: 1)),
      );
      await tester.pump();
      await tester.pump();
      expect(active.delta?.toPlainText(), 'xParagraph 1');
      expect(rebuilt, {active});
    } finally {
      debugOnRebuildDirtyWidget = previous;
      await tester.pumpWidget(const SizedBox.shrink());
      scroll.dispose();
      editor.dispose();
    }
  });
}
