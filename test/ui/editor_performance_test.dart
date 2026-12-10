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

  testWidgets('large IME paste keeps styled text, reveals the caret, and undoes in one step', (
    tester,
  ) async {
    final first = paragraphNode(
      delta: Delta()
        ..insert('before ', attributes: {'bold': true})
        ..insert('after', attributes: {'italic': true}),
    );
    final following = paragraphNode(text: 'following paragraph');
    final editor = EditorState(
      document: Document(root: pageNode(children: [first, following])),
      splitLongImeInsertions: true,
    );
    final scroll = EditorScrollController(editorState: editor, cacheExtent: 0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppFlowyEditor(
            editorState: editor,
            editorScrollController: scroll,
            header: const SizedBox(height: 80),
          ),
        ),
      ),
    );
    final selection = Selection.collapsed(Position(path: [0], offset: 7));
    editor.selection = selection;
    await tester.pump();

    final lines = List.generate(70, (index) => 'Line $index: ${'word ' * 16}');
    final paste = lines.join('\n');
    final before = editor.document.toJson();
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: ' before ${paste}after',
        selection: TextSelection.collapsed(offset: 8 + paste.length),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();

    final paragraphs = editor.document.root.children;
    final last = paragraphs[lines.length - 1];
    expect(paragraphs.map((node) => node.delta!.toPlainText()), [
      'before ${lines.first}',
      ...lines.skip(1).take(lines.length - 2),
      '${lines.last}after',
      'following paragraph',
    ]);
    expect(last.delta!.last.attributes, {'italic': true});
    expect(last.delta!.first.attributes, {'bold': true});
    expect(paragraphs.last, same(following));
    expect(
      editor.selection,
      Selection.collapsed(Position(path: [lines.length - 1], offset: lines.last.length)),
    );
    expect(last.key.currentContext, isNotNull);
    final caret = editor.selectionRects().single;
    expect(caret.top, greaterThanOrEqualTo(0));
    expect(caret.bottom, lessThan(tester.view.physicalSize.height / tester.view.devicePixelRatio));
    expect(paragraphs[20].key.currentContext, isNull);
    expect(editor.undoManager.undoStack.length, 1);

    final after = editor.document.toJson();
    editor.undoManager.undo();
    expect(editor.document.toJson(), before);
    expect(editor.selection, selection);
    await tester.pump();
    await tester.pump();
    expect(first.key.currentContext, isNotNull);
    editor.undoManager.redo();
    expect(editor.document.toJson(), after);
    await tester.pump();
    await tester.pump();
    expect(editor.document.root.children[lines.length - 1].key.currentContext, isNotNull);

    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: ' ${lines.last}!after',
        selection: TextSelection.collapsed(offset: lines.last.length + 2),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(
      editor.document.root.children[lines.length - 1].delta!.toPlainText(),
      '${lines.last}!after',
    );
    editor.undoManager.undo();
    expect(editor.document.toJson(), after);

    await tester.pumpWidget(const SizedBox.shrink());
    scroll.dispose();
    editor.dispose();
  });
}
