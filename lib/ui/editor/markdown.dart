import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:mime/mime.dart';

import '../../data/blobs/binary_ref.dart';
import '../../data/blobs/binary_resolver.dart';
import 'editor_commands.dart';

const _maxMarkdownPhotoBytes = 2 * 1024 * 1024;

Future<String> noteToMarkdown(
  Map<String, Object?> document, {
  BinaryResolver binaries = const BinaryResolver(),
}) async {
  if (document['document'] == null) return '';
  final export = Document.fromJson(Map<String, dynamic>.from(document));
  final urls = <String, String?>{};
  for (final image in _imageBlocks(export.root)) {
    final url = image.attributes[ImageBlockKeys.url];
    if (url is! String) continue;
    if (!urls.containsKey(url)) urls[url] = await _markdownPhoto(url, binaries);
    image.updateAttributes({ImageBlockKeys.url: urls[url]});
  }
  return documentToMarkdown(export, customParsers: const [_ParagraphParser(), _DashedParser()]);
}

Iterable<Node> _imageBlocks(Node node) sync* {
  if (node.type == ImageBlockKeys.type) yield node;
  for (final child in node.children) {
    yield* _imageBlocks(child);
  }
}

Future<String?> _markdownPhoto(String url, BinaryResolver binaries) async {
  try {
    final bytes = await binaries.loadBinary(url);
    if (bytes == null) {
      return url.startsWith(BinaryRef.prefix) || url.startsWith('data:') ? null : url;
    }
    if (bytes.length >= _maxMarkdownPhotoBytes) return null;
    final originalMime = url.startsWith('data:') ? UriData.parse(url).mimeType : null;
    final detectedMime = originalMime ?? lookupMimeType('', headerBytes: bytes);
    final mimeType = detectedMime != null && detectedMime.startsWith('image/')
        ? detectedMime
        : 'image/octet-stream';
    return UriData.fromBytes(bytes, mimeType: mimeType).toString();
  } catch (_) {
    return null;
  }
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
