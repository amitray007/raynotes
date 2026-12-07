/// Pure helpers that read the editor document JSON without the editor package,
/// so the store, search and sync stay independent of the editor.
library;

const _maxTitle = 120;
const _maxPreview = 160;
final _tagPattern = RegExp(r'(?:^|\s)#([\p{L}\p{N}_-]+)', unicode: true);

/// Text derived from a note document.
class NoteText {
  const NoteText({
    required this.title,
    required this.preview,
    required this.plainText,
    required this.tags,
  });

  final String title;
  final String preview;
  final String plainText;
  final List<String> tags;
}

/// A new note document. [headingLevel] 1 is the Title style, which Notes uses
/// for new notes by default; null starts with body text.
Map<String, Object?> emptyNoteDocument({int? headingLevel = 1}) => {
  'document': {
    'type': 'page',
    'children': [
      {
        'type': headingLevel == null ? 'paragraph' : 'heading',
        'data': {'level': ?headingLevel, 'delta': <Object?>[]},
      },
    ],
  },
};

/// A document whose first line is [title], used for notes created from text.
Map<String, Object?> noteDocumentFromLines(List<String> lines) => {
  'document': {
    'type': 'page',
    'children': [
      for (final (index, line) in lines.indexed)
        {
          'type': index == 0 ? 'heading' : 'paragraph',
          'data': {
            if (index == 0) 'level': 1,
            'delta': [
              if (line.isNotEmpty) {'insert': line},
            ],
          },
        },
    ],
  },
};

NoteText readNoteText(Map<String, Object?> document) {
  final lines = documentLines(document);
  final nonEmpty = lines.map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  final plainText = lines.join('\n');
  return NoteText(
    title: nonEmpty.isEmpty ? '' : _clip(nonEmpty.first, _maxTitle),
    preview: _clip(nonEmpty.skip(1).join(' '), _maxPreview),
    plainText: plainText,
    tags: extractTags(plainText),
  );
}

/// One string per text block, in document order, nested blocks included.
List<String> documentLines(Map<String, Object?> document) {
  final root = document['document'];
  if (root is! Map) return const [];
  final lines = <String>[];
  void walk(Object? node) {
    if (node is! Map) return;
    final data = node['data'];
    if (data is Map && data['delta'] is List) {
      lines.add(deltaText(data['delta'] as List));
    }
    final children = node['children'];
    if (children is List) children.forEach(walk);
  }

  final children = root['children'];
  if (children is List) children.forEach(walk);
  return lines;
}

String deltaText(List<Object?> delta) =>
    delta.whereType<Map>().map((op) => op['insert']).whereType<String>().join();

/// The first photo in the document, as base64, for list thumbnails.
String? firstImage(Map<String, Object?> document) {
  String? found;
  _anyNode(document, (node) {
    final data = node['data'];
    if (node['type'] == 'image' && data is Map && data['url'] is String) {
      found = data['url'] as String;
      return true;
    }
    return false;
  });
  return found;
}

/// True when the document has at least one checklist item.
bool hasChecklist(Map<String, Object?> document) =>
    _anyNode(document, (node) => node['type'] == 'todo_list');

List<String> extractTags(String text) =>
    _tagPattern.allMatches(text).map((m) => m.group(1)!.toLowerCase()).toSet().toList()..sort();

bool _anyNode(Map<String, Object?> document, bool Function(Map node) test) {
  bool visit(Object? node) {
    if (node is! Map) return false;
    if (test(node)) return true;
    final children = node['children'];
    return children is List && children.any(visit);
  }

  return visit(document['document']);
}

String _clip(String text, int max) => text.length <= max ? text : '${text.substring(0, max - 1)}…';
