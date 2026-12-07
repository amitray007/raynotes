import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/editor/editor_commands.dart';
import 'package:raynotes/ui/editor/markdown.dart';
import 'package:raynotes/ui/editor/markdown_import.dart';

const sample = '''# Trip plan
Some **bold**, _italic_, ~~old~~ and `code` with a [link](https://x.org).
## Packing
- [ ] Passport
- [x] Charger
* Socks
- Hat
	- nested dash
1. First
2. Second
> Pack light
`let x = 1`
---''';

List<Node> nodes(Map<String, Object?> doc) =>
    Document.fromJson(Map<String, dynamic>.from(doc)).root.children;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Markdown becomes headings, lists, checklists, quotes and Monostyled', () {
    final blocks = nodes(markdownToNote(sample));
    expect(blocks.map((n) => n.type), [
      'heading',
      'paragraph',
      'heading',
      'todo_list',
      'todo_list',
      'bulleted_list',
      'bulleted_list',
      'numbered_list',
      'numbered_list',
      'quote',
      'paragraph',
      'divider',
    ]);
    expect(blocks[0].attributes['level'], 1);
    expect(blocks[3].attributes['checked'], false);
    expect(blocks[4].attributes['checked'], true);
    expect(blocks[5].attributes[dashedKey], isNull);
    expect(blocks[6].attributes[dashedKey], true);
    expect(blocks[10].attributes[monostyledKey], true);
    expect(blocks[10].delta!.toPlainText(), 'let x = 1');
    final nested = blocks[6].children.single;
    expect(nested.attributes[dashedKey], true);
    expect(nested.delta!.toPlainText(), 'nested dash');
  });

  test('inline styles and links are kept', () {
    final line = nodes(markdownToNote(sample))[1].delta!.toList().cast<TextInsert>();
    Map<String, dynamic>? style(String text) => line.firstWhere((o) => o.text == text).attributes;
    expect(style('bold'), {'bold': true});
    expect(style('italic'), {'italic': true});
    expect(style('old'), {'strikethrough': true});
    expect(style('code'), {'code': true});
    expect(style('link'), {'href': 'https://x.org'});
  });

  test('fenced code becomes Monostyled lines', () {
    final blocks = nodes(markdownToNote('```dart\nfinal a = 1;\n\nb();\n```\nafter'));
    expect(blocks.map((n) => n.delta!.toPlainText()), ['final a = 1;', '', 'b();', 'after']);
    expect(blocks.take(3).every((n) => n.attributes[monostyledKey] == true), isTrue);
  });

  test('an empty file gives one empty line', () {
    expect(nodes(markdownToNote('')), hasLength(1));
  });

  test('export then import gives the same document', () {
    final first = markdownToNote(sample);
    final markdown = noteToMarkdown(first);
    final again = markdownToNote(markdown);
    expect(again, first);
    expect(noteToMarkdown(again), markdown);
  });
}
