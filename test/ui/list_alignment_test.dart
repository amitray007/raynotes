import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_style.dart';

void main() {
  for (final scale in [1.0, 1.5]) {
    testWidgets('list text shares one column and markers center on the line at ${scale}x', (
      tester,
    ) async {
      final editor = EditorState(
        document: Document(
          root: pageNode(
            children: [
              paragraphNode(text: 'Body'),
              todoListNode(checked: false, text: 'Todo'),
              bulletedListNode(text: 'Bullet'),
              for (var i = 0; i < 10; i++) numberedListNode(delta: Delta()..insert('Number $i')),
            ],
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: notesTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final colors = NotesColors.of(context);
                return AppFlowyEditor(
                  editorState: editor,
                  editorStyle: notesEditorStyle(colors, scale: scale),
                  blockComponentBuilders: notesBlockBuilders(colors, editor: editor),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Rect text(String value) => tester.getRect(
        find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == value).first,
      );
      final body = text('Body');
      final todo = text('Todo');
      // Every list type starts its text one list indent in from the body.
      for (final item in [todo, text('Bullet'), text('Number 0'), text('Number 9')]) {
        expect(item.left - body.left, closeTo(listIndent * scale, 0.01));
      }
      // Paragraphs and list items are one line box apart, with no gap.
      expect(todo.height, closeTo(17 * noteLineHeight * scale, 0.5));
      expect(todo.top - body.bottom, closeTo(0, 0.01));

      final circle = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is AnimatedContainer && w.constraints?.maxWidth == 22 * scale,
        ),
      );
      expect(circle.center.dy, closeTo(todo.center.dy, 0.5));
      expect(circle.left, closeTo(body.left, 0.01));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
