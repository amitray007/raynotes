import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/editor_style.dart';

Map<String, Object?> _paragraph(String text) => {
  'type': 'paragraph',
  'data': {
    'delta': [
      {'insert': text},
    ],
  },
};

void main() {
  testWidgets('a table without stored sizes lines up with the text', (tester) async {
    // Tables from other editors can leave out the default cell sizes.
    final editor = EditorState(
      document: Document.fromJson({
        'document': {
          'type': 'page',
          'children': [
            _paragraph('Before'),
            {
              'type': 'table',
              'data': {'colsLen': 2, 'rowsLen': 2},
              'children': [
                for (var col = 0; col < 2; col++)
                  for (var row = 0; row < 2; row++)
                    {
                      'type': 'table/cell',
                      'data': {'colPosition': col, 'rowPosition': row},
                      'children': [_paragraph('Cell $col$row')],
                    },
              ],
            },
          ],
        },
      }),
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
                editorStyle: notesEditorStyle(colors),
                blockComponentBuilders: notesBlockBuilders(colors, editor: editor),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    Finder text(String value) =>
        find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == value);
    final before = tester.getTopLeft(text('Before'));
    final header = tester.getTopLeft(text('Cell 00'));
    // One border plus the cell padding: no room kept for hover buttons.
    expect(header.dx - before.dx, 9);

    FontWeight? weight(String value) => tester
        .widget<RichText>(text(value))
        .text
        .getSpanForPosition(const TextPosition(offset: 0))
        ?.style
        ?.fontWeight;
    expect(weight('Cell 00'), FontWeight.w600);
    expect(weight('Cell 01'), isNot(FontWeight.w600));
  });
}
