import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/collapsible.dart';
import 'package:raynotes/ui/editor/editor_style.dart';

void main() {
  testWidgets('a heading straight after text gets space, one after a blank line does not', (
    tester,
  ) async {
    final editor = EditorState(
      document: Document(
        root: pageNode(
          children: [
            headingNode(level: 1, text: 'Plan'),
            headingNode(level: 2, text: 'First'),
            paragraphNode(text: 'Body'),
            headingNode(level: 2, text: 'Second'),
          ],
        ),
      ),
    );
    final folds = CollapsibleBlocks(editor);
    addTearDown(folds.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: notesTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => AppFlowyEditor(
              editorState: editor,
              editorStyle: notesEditorStyle(NotesColors.of(context)),
              blockComponentBuilders: notesBlockBuilders(NotesColors.of(context), editor: editor),
              blockWrapper: (context, {required node, required child}) =>
                  folds.wrap(context, node: node, child: child),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Rect text(String value) => tester.getRect(
      find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == value).first,
    );
    expect(text('First').top - text('Plan').bottom, closeTo(4.5, 0.5));
    expect(text('Second').top - text('Body').bottom, closeTo(headingGap, 0.5));

    // Emptying the line above closes the gap; typing opens it again.
    final before = text('Second').top;
    final body = editor.getNodeAtPath([2])!;
    await editor.apply(editor.transaction..deleteText(body, 0, 4));
    await tester.pumpAndSettle();
    expect(before - text('Second').top, closeTo(headingGap, 0.5));
    await editor.apply(editor.transaction..insertText(body, 0, 'New'));
    await tester.pumpAndSettle();
    expect(text('Second').top, closeTo(before, 0.5));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an empty line has the height and caret of its own style', (tester) async {
    Future<(Rect, double)> measure(Node node) async {
      final editor = EditorState(
        document: Document(
          root: pageNode(
            children: [
              node,
              paragraphNode(text: 'After'),
            ],
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: notesTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => AppFlowyEditor(
                key: ObjectKey(editor),
                editorState: editor,
                editorStyle: notesEditorStyle(NotesColors.of(context)),
                blockComponentBuilders: notesBlockBuilders(NotesColors.of(context), editor: editor),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Title'), findsNothing);
      final caret = node.selectable!.getCursorRectInPosition(Position(path: [0]))!;
      final after = tester.getRect(
        find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == 'After').first,
      );
      return (caret, after.top);
    }

    for (final make in <Node Function(String)>[
      (text) => headingNode(level: 1, text: text),
      (text) => headingNode(level: 2, text: text),
      (text) => paragraphNode(text: text),
      (text) => bulletedListNode(text: text),
      (text) => todoListNode(checked: false, text: text),
    ]) {
      final (emptyCaret, emptyEnd) = await measure(make(''));
      final (caret, end) = await measure(make('x'));
      expect(emptyEnd, closeTo(end, 0.5));
      expect(emptyCaret.height, closeTo(caret.height, 0.5));
    }
    final (title, _) = await measure(headingNode(level: 1, text: ''));
    expect(title.height, closeTo(37.5, 0.5));
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      final bullet = text('Bullet');
      expect(bullet.height, closeTo(17 * listLineHeight * scale, 0.5));
      expect(text('Number 1').top - text('Number 0').top, closeTo(bullet.height, 0.5));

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
