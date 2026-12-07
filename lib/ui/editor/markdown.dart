import 'package:appflowy_editor/appflowy_editor.dart';

import 'editor_commands.dart';

String noteToMarkdown(Map<String, Object?> document) {
  if (document['document'] == null) return '';
  return documentToMarkdown(
    Document.fromJson(Map<String, dynamic>.from(document)),
    customParsers: const [_ParagraphParser(), _DashedParser()],
  );
}

/// Writes a Monostyled line as inline code, as Notes does.
class _ParagraphParser extends TextNodeParser {
  const _ParagraphParser();

  @override
  String transform(Node node, DocumentMarkdownEncoder? encoder) {
    final text = node.delta?.toPlainText() ?? '';
    if (node.attributes[monostyledKey] != true || text.trim().isEmpty) {
      return super.transform(node, encoder);
    }
    return '`$text`\n';
  }
}

/// Writes a dashed line as a Markdown list item with a dash.
class _DashedParser extends BulletedListNodeParser {
  const _DashedParser();

  @override
  String transform(Node node, DocumentMarkdownEncoder? encoder) {
    final markdown = super.transform(node, encoder);
    return node.attributes[dashedKey] == true ? '-${markdown.substring(1)}' : markdown;
  }
}
