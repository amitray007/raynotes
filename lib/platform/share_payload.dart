import 'dart:typed_data';

import '../data/blobs/binary_resolver.dart';
import '../data/blobs/blob_store.dart';

/// Uses the same delta attributes and photo values as the note editor.
Future<List<Map<String, Object?>>> shareBlocks(
  Map<Object?, Object?> payload, {
  BinaryResolver binaries = const BinaryResolver(),
}) async {
  final images = (payload['images'] as List? ?? const []).whereType<Uint8List>();
  for (final bytes in images) {
    checkBlobSize(bytes.length);
  }
  final blocks = <Map<String, Object?>>[];
  for (final value in (payload['text'] as List? ?? const []).whereType<String>()) {
    if (value.trim().isEmpty) continue;
    for (final line in value.split(RegExp(r'\r\n?|\n'))) {
      blocks.add({
        'type': 'paragraph',
        'data': {'delta': _linkedText(line)},
      });
    }
  }
  for (final bytes in images) {
    if (bytes.isEmpty) continue;
    blocks.add({
      'type': 'image',
      'data': {'url': await binaries.storeBinary(bytes)},
    });
  }
  if (blocks.isNotEmpty && blocks.last['type'] == 'image') {
    blocks.add({
      'type': 'paragraph',
      'data': {'delta': <Object?>[]},
    });
  }
  return blocks;
}

final _url = RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false);
final _endPunctuation = RegExp(r'[.,;:!?]+$');

List<Map<String, Object?>> _linkedText(String line) {
  final ops = <Map<String, Object?>>[];
  var start = 0;
  for (final match in _url.allMatches(line)) {
    var url = match[0]!.replaceFirst(_endPunctuation, '');
    if (url.endsWith(')') && '('.allMatches(url).length < ')'.allMatches(url).length) {
      url = url.substring(0, url.length - 1);
    }
    if (Uri.tryParse(url)?.host.isNotEmpty != true) continue;
    if (start < match.start) ops.add({'insert': line.substring(start, match.start)});
    ops.add({
      'insert': url,
      'attributes': {'href': url},
    });
    start = match.start + url.length;
  }
  if (start < line.length) ops.add({'insert': line.substring(start)});
  return ops;
}

Map<String, Object?> appendShare(Map<String, Object?> document, List<Map<String, Object?>> blocks) {
  final root = (document['document'] as Map).cast<String, Object?>();
  return {
    ...document,
    'document': {
      ...root,
      'children': [...?root['children'] as List?, ...blocks],
    },
  };
}
