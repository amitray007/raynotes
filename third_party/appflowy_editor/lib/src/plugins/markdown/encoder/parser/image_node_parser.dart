import 'package:appflowy_editor/appflowy_editor.dart';

class ImageNodeParser extends NodeParser {
  const ImageNodeParser();

  @override
  String get id => ImageBlockKeys.type;

  @override
  String transform(Node node, DocumentMarkdownEncoder? encoder) {
    final url = node.attributes[ImageBlockKeys.url];
    final photo = url is String && url.isNotEmpty ? '![]($url)' : '[Photo]';
    return node.next == null ? photo : '$photo\n';
  }
}
