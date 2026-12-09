import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/editor/find_in_note.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Find in Note drops matches in a deleted block', (tester) async {
    final first = paragraphNode(text: 'matching phrase');
    final second = paragraphNode(text: 'matching phrase twice');
    final document = Document.blank()..insert([0], [first, second]);
    final editor = EditorState(document: document)..disableSealTimer = true;
    final find = FindController(editor)..setQuery('matching phrase');

    await editor.apply(editor.transaction..deleteNode(first));
    find.refresh();
    await tester.pump(const Duration(milliseconds: 121));

    expect(find.matches.map((hit) => hit.node), [second]);
    find.dispose();
    editor.dispose();
  });

  test('Find in Note steps through current matches after a block changes type', () async {
    final first = paragraphNode(text: 'needle');
    final second = paragraphNode(text: 'another needle');
    final editor = EditorState(document: Document.blank()..insert([0], [first, second]))
      ..disableSealTimer = true;
    addTearDown(editor.dispose);
    final find = FindController(editor)..setQuery('needle');
    addTearDown(find.dispose);

    final heading = headingNode(level: 1, delta: first.delta);
    await editor.apply(editor.transaction..updateNodeType(first, heading.type, heading.attributes));
    find.step(1);

    final replacement = editor.document.nodeAtPath([0]);
    expect(replacement?.type, heading.type);
    expect(find.matches.map((hit) => hit.node), [replacement, second]);
    expect(find.current, 1);
    expect(find.hasMatches(first), isFalse);
  });

  test('Find in Note can close before a deleted match refreshes', () async {
    final node = paragraphNode(text: 'needle');
    final editor = EditorState(document: Document.blank()..insert([0], [node]))
      ..disableSealTimer = true;
    addTearDown(editor.dispose);
    final find = FindController(editor)..setQuery('needle');
    addTearDown(find.dispose);

    await editor.apply(editor.transaction..deleteNode(node));
    find.close();

    expect(find.matches, isEmpty);
    expect(find.hasMatches(node), isFalse);
  });

  test('remote delete and insert leave live children without recording history', () async {
    final first = paragraphNode(
      text: 'first',
      children: [paragraphNode(text: 'nested')],
    );
    final second = paragraphNode(text: 'second');
    final document = Document.blank()..insert([0], [first, second]);
    final editor = EditorState(document: document)..disableSealTimer = true;
    final transaction = editor.transaction
      ..add(DeleteOperation([0], [first]), transform: false)
      ..add(InsertOperation([1], [first]), transform: false);

    await editor.apply(transaction, isRemote: true);
    expect(document.root.children, [second, first]);
    expect(editor.undoManager.undoStack.isEmpty, isTrue);
    void listener() {}
    first.addListener(listener);
    first.removeListener(listener);
    first.children.single.addListener(listener);
    first.children.single.removeListener(listener);

    final raw = DeleteOperation([1], [first]).toJson();
    final remote = editor.transaction..add(DeleteOperation.fromJson(raw));
    await editor.apply(remote, isRemote: true);
    expect(document.root.children, [second]);
    expect(editor.undoManager.undoStack.isEmpty, isTrue);
    editor.dispose();
  });
}
