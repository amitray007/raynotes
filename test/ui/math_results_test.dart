import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/editor/math_results.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ordinary arithmetic respects precedence, grouping, signs and decimals', () {
    expect(mathResult('12*3='), '36');
    expect(mathResult('12 + 3 × 4 ='), '24');
    expect(mathResult('(-4 + .5) ÷ -2='), '1.75');
    expect(mathResult('0.1 + 0.2='), '0.3');
    expect(mathResult('−0='), '0');
  });

  test('rejects text, incomplete input, excessive length and nonfinite results', () {
    for (final input in ['', '1+2', 'x+2=', '1 2=', '2*(3=', '1/0=', '2+2==', '${'1' * 121}=']) {
      expect(mathResult(input), isNull, reason: input);
    }
  });

  test('typed equals inserts a result that can be undone and redone separately', () async {
    final node = paragraphNode(text: '12*3');
    final editor = EditorState(document: Document.blank()..insert([0], [node]));
    addTearDown(editor.dispose);
    editor.selection = Selection.collapsed(Position(path: [0], offset: 4));

    expect(await insertMathResultEvent.handler(editor), isTrue);
    expect(node.delta?.toPlainText(), '12*3= 36');
    expect(editor.selection?.end.offset, 8);
    editor.undoManager.undo();
    expect(node.delta?.toPlainText(), '12*3=');
    expect(editor.selection?.end.offset, 5);
    editor.undoManager.redo();
    expect(node.delta?.toPlainText(), '12*3= 36');
    expect(await insertMathResultEvent.handler(editor), isFalse);
  });

  test('only suggests a result at the end of the active arithmetic line', () {
    final editor = EditorState(
      document: Document.blank()..insert([0], [paragraphNode(text: '12*3=')]),
    );
    addTearDown(editor.dispose);
    editor.selection = Selection.collapsed(Position(path: [0], offset: 4));
    expect(mathSuggestionAt(editor), isNull);
    editor.selection = Selection.collapsed(Position(path: [0], offset: 5));
    expect(mathSuggestionAt(editor)?.result, '36');
    editor.selection = Selection.single(path: [0], startOffset: 0, endOffset: 5);
    expect(mathSuggestionAt(editor), isNull);
  });
}
