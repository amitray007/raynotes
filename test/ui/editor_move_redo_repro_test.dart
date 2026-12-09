import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';

Iterable<String?> _texts(Document document) =>
    document.root.children.map((node) => node.delta?.toPlainText());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (target, moved) in [
    (1, ['A', 'B']),
    (2, ['B', 'A']),
  ]) {
    test('move first block to [$target], undo, then redo', () async {
      final a = paragraphNode(text: 'A');
      final b = paragraphNode(text: 'B');
      final editor = EditorState(document: Document.blank()..insert([0], [a, b]))
        ..disableSealTimer = true;
      addTearDown(editor.dispose);

      await editor.apply(editor.transaction..moveNode([target], a));
      expect(_texts(editor.document), moved);
      editor.undoManager.undo();
      expect(_texts(editor.document), ['A', 'B']);
      editor.undoManager.redo();
      expect(_texts(editor.document), moved);
    });
  }

  test('reinserting a disposed history node moves its live copy', () async {
    final original = paragraphNode(
      text: 'A',
      children: [paragraphNode(text: 'nested')],
    );
    final b = paragraphNode(text: 'B');
    final editor = EditorState(document: Document.blank()..insert([0], [original, b]))
      ..disableSealTimer = true;
    addTearDown(editor.dispose);

    await editor.apply(editor.transaction..deleteNode(original));
    editor.undoManager.undo();
    final restored = editor.document.nodeAtPath([0])!;
    expect(restored, isNot(same(original)));
    expect(restored.id, original.id);

    final move = editor.transaction..add(InsertOperation([2], [original]), transform: false);
    await editor.apply(move);

    expect(editor.document.root.children, [b, restored]);
    expect(restored.children.single.delta?.toPlainText(), 'nested');
  });

  for (final index in [1, 5]) {
    test('delete [$index] with too few live nodes keeps its history payload', () async {
      final a = paragraphNode(text: 'A');
      final b = paragraphNode(text: 'B');
      final ghost = paragraphNode(text: 'ghost');
      addTearDown(ghost.dispose);
      final editor = EditorState(document: Document.blank()..insert([0], [a, b]))
        ..disableSealTimer = true;
      addTearDown(editor.dispose);

      final transaction = editor.transaction
        ..add(DeleteOperation([index], [b, ghost]), transform: false);
      await editor.apply(transaction);

      final op = editor.undoManager.undoStack.last.operations.single as DeleteOperation;
      expect(op.nodes, [b, ghost]);
      expect(_texts(editor.document), index == 1 ? ['A'] : ['A', 'B']);
    });
  }
}
