import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/find_in_note.dart';

EditorState editorWith(List<Node> nodes) =>
    EditorState(document: Document.blank()..insert([0], nodes));

String textAt(EditorState e, int i) => e.getNodeAtPath([i])!.delta!.toPlainText();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Node mixed() => paragraphNode(
    delta: Delta()
      ..insert('say foo ')
      ..insert('loud', attributes: {'bold': true})
      ..insert(' Foo'),
  );

  testWidgets('Find search and separate navigation controls work on a narrow screen', (
    tester,
  ) async {
    final editor = editorWith([paragraphNode(text: 'one one')]);
    final search = FindController(editor);
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: notesTheme(Brightness.light),
        home: lg.GlassFrostedScope(
          chrome: true,
          overlays: true,
          child: Center(
            child: SizedBox(
              width: 304,
              child: FindBar(controller: search, onDone: () => closed = true),
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(CupertinoTextField), 'one');
    await tester.pump();
    expect(search.count, '1 of 2');
    await tester.tap(find.byIcon(CupertinoIcons.chevron_down));
    await tester.pump();
    expect(search.count, '2 of 2');
    await tester.tap(find.byIcon(CupertinoIcons.chevron_up));
    await tester.pump();
    expect(search.count, '1 of 2');
    await tester.tap(find.byIcon(CupertinoIcons.xmark));
    expect(closed, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    search.dispose();
    editor.dispose();
  });

  test('Replace All rewrites every match in every text node', () async {
    final editor = editorWith([
      mixed(),
      headingNode(level: 2, text: 'Foo bar'),
      bulletedListNode(text: 'no match'),
      todoListNode(checked: true, text: 'foofoo'),
    ]);
    final find = FindController(editor)..setQuery('foo');
    expect(find.matches, hasLength(5));
    await find.replaceAll('bazz');
    expect(
      [for (var i = 0; i < 4; i++) textAt(editor, i)],
      ['say bazz loud bazz', 'bazz bar', 'no match', 'bazzbazz'],
    );
    expect(find.matches, isEmpty);
    expect(editor.getNodeAtPath([3])!.attributes['checked'], true);
    expect(editor.getNodeAtPath([1])!.attributes['level'], 2);
  });

  test('replacing keeps the formatting outside the match', () async {
    final editor = editorWith([mixed()]);
    final find = FindController(editor)..setQuery('foo');
    await find.replaceAll('x');
    final ops = editor.getNodeAtPath([0])!.delta!.toList();
    final bold = ops.where((o) => o.attributes?['bold'] == true).single;
    expect((bold as TextInsert).text, 'loud');
    expect(textAt(editor, 0), 'say x loud x');
  });

  test('Replace swaps the current match and moves to the next', () async {
    final editor = editorWith([mixed(), paragraphNode(text: 'foo')]);
    final find = FindController(editor)..setQuery('foo');
    expect(find.matches, hasLength(3));
    await find.replaceCurrent('1');
    expect(textAt(editor, 0), 'say 1 loud Foo');
    expect(find.matches, hasLength(2));
    expect(find.current, 0);
    find.step(1);
    await find.replaceCurrent('2');
    expect(textAt(editor, 0), 'say 1 loud Foo');
    expect(textAt(editor, 1), '2');
  });

  test('Match Case and Whole Words constrain Find and both replacements', () async {
    final editor = editorWith([
      paragraphNode(text: '🐱 Cat cat scatter Cat_ Cat.'),
      paragraphNode(text: 'Cat CAT'),
    ]);
    final find = FindController(editor)..setQuery('Cat');
    expect(find.matches, hasLength(7));
    find.setOptions(matchCase: true, wholeWords: true);
    expect(find.matches.map((hit) => hit.start), [3, 24, 0]);
    await find.replaceCurrent('Dog');
    expect(textAt(editor, 0), '🐱 Dog cat scatter Cat_ Cat.');
    await find.replaceAll('Lion');
    expect(textAt(editor, 0), '🐱 Dog cat scatter Cat_ Lion.');
    expect(textAt(editor, 1), 'Lion CAT');
  });

  test('Find treats regex metacharacters literally and uses Unicode word edges', () {
    final editor = editorWith([paragraphNode(text: 'a.b axb éa.b a.b猫 a.b.')]);
    final matches = findMatches(editor.document, 'a.b', wholeWords: true);
    expect(matches.map((hit) => hit.start), [0, 18]);
  });

  test('a replacement that holds the query does not loop on itself', () async {
    final editor = editorWith([paragraphNode(text: 'a a')]);
    final find = FindController(editor)..setQuery('a');
    await find.replaceCurrent('aa');
    expect(textAt(editor, 0), 'aa a');
    expect(find.current, 2);
  });
}
