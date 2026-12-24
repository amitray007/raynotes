import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';

Node _line(String text) => paragraphNode(text: text);

EditorState _editor(List<Node> blocks) {
  final editor = EditorState(
    document: Document(root: pageNode(children: blocks)),
  );
  addTearDown(editor.dispose);
  return editor;
}

/// Each block as `type:text`, with two spaces per level of nesting.
List<String> _outline(EditorState editor) {
  List<String> read(Node node, String indent) => [
    for (final child in node.children) ...[
      '$indent${child.type}:${child.delta?.toPlainText() ?? child.attributes['url'] ?? ''}',
      ...read(child, '$indent  '),
    ],
  ];
  return read(editor.document.root, '');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a refused edit does not reach the next note', () async {
    final readOnly = _editor([_line('Private line')])..editable = false;
    await readOnly.apply(readOnly.transaction..insertText(readOnly.getNodeAtPath([0])!, 0, 'x'));
    final other = _editor([_line('Title'), _line('Body')]);
    await other.apply(other.transaction..insertText(other.getNodeAtPath([1])!, 4, '!'));
    expect(_outline(other), ['paragraph:Title', 'paragraph:Body!']);
  });
}
