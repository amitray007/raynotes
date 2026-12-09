import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_style.dart';

void main() {
  testWidgets('mounted blocks repaint when the editor theme changes', (tester) async {
    final quote = quoteNode(delta: Delta()..insert('Quote text'));
    final editor = EditorState(
      document: Document(
        root: pageNode(
          children: [
            quote,
            paragraphNode(text: 'Body text'),
          ],
        ),
      ),
    );
    final scroll = EditorScrollController(editorState: editor);

    Future<void> show(Brightness brightness) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: notesTheme(brightness),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final colors = NotesColors.of(context);
                return AppFlowyEditor(
                  editorState: editor,
                  editorScrollController: scroll,
                  editorStyle: notesEditorStyle(colors, dark: brightness == Brightness.dark),
                  blockComponentBuilders: notesBlockBuilders(colors, editor: editor),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Color? textColor(String text) {
      final rich = tester.widget<RichText>(
        find.byWidgetPredicate((widget) => widget is RichText && widget.text.toPlainText() == text),
      );
      return rich.text.getSpanForPosition(const TextPosition(offset: 0))?.style?.color ??
          rich.text.style?.color;
    }

    await show(Brightness.dark);
    expect(textColor('Quote text'), NotesColors.dark.secondaryLabel);
    final quoteState = quote.key.currentState;
    await show(Brightness.light);
    expect(textColor('Quote text'), NotesColors.light.secondaryLabel);
    expect(textColor('Body text'), noteInk(NotesColors.light));
    expect(quote.key.currentState, same(quoteState));

    await tester.pumpWidget(const SizedBox.shrink());
    scroll.dispose();
    editor.dispose();
  });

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
