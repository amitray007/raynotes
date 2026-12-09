/// Pure helpers that read the editor document JSON without the editor package,
/// so the store, search and sync stay independent of the editor.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:characters/characters.dart';

import 'blobs/binary_resolver.dart';

const _maxTitle = 120;
const _maxPreview = 160;
final _wordPattern = RegExp(r"[\p{L}\p{M}\p{N}]+(?:['’-][\p{L}\p{M}\p{N}]+)*", unicode: true);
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

class NoteOverview {
  const NoteOverview({
    required this.words,
    required this.characters,
    required this.openTasks,
    required this.completedTasks,
  });

  final int words;
  final int characters;
  final int openTasks;
  final int completedTasks;

  int get readingMinutes => (words / 225).ceil();
}

NoteOverview readNoteOverview(Map<String, Object?> document) {
  final text = documentLines(document).join('\n');
  var open = 0;
  var completed = 0;
  _anyNode(document, (node) {
    if (node['type'] == 'todo_list') {
      if (_isChecked(node)) {
        completed++;
      } else {
        open++;
      }
    }
    return false;
  });
  return NoteOverview(
    words: _wordPattern.allMatches(text).length,
    characters: text.characters.length,
    openTasks: open,
    completedTasks: completed,
  );
}

const attachmentBlockType = 'attachment';

/// The cover is stored inside the editable document so Note Lock seals it.
const pageCoverAttribute = 'raynotesPageCover';
const pagePhotoAttribute = 'raynotesPageBackgroundPhoto';

Map? readPagePhoto(Map<String, Object?> document) => switch (document['document']) {
  {'data': {pagePhotoAttribute: final Map photo}} => photo,
  _ => null,
};

String? readPageCover(Map<String, Object?> document) => switch (document['document']) {
  {'data': {pageCoverAttribute: final String cover}} => cover,
  _ => null,
};

bool hasNoteContent(Map<String, Object?> document) =>
    readPageCover(document)?.isNotEmpty == true ||
    readPagePhoto(document) != null ||
    readNoteText(document).plainText.trim().isNotEmpty ||
    _anyNode(
      document,
      (node) => const {
        'divider',
        'table',
        'image',
        'todo_list',
        attachmentBlockType,
      }.contains(node['type']),
    );

Iterable<String> notePhotos(Object? node) => _nodeBinaryValues(node, 'image', 'url');

Iterable<String> noteAttachmentValues(Object? node) =>
    _nodeBinaryValues(node, attachmentBlockType, 'bytes');

Iterable<String> _nodeBinaryValues(Object? node, String type, String field) sync* {
  if (node is! Map) return;
  final data = node['data'];
  if (node['type'] == type && data is Map && data[field] is String) {
    yield data[field] as String;
  }
  final children = node['children'];
  if (children is List) {
    for (final child in children) {
      yield* _nodeBinaryValues(child, type, field);
    }
  }
}

/// Attachment metadata can be read without loading the file.
class NoteAttachment {
  const NoteAttachment._(this.name, this.size, this.encodedBytes);

  factory NoteAttachment.fromBytes(String name, List<int> bytes) =>
      NoteAttachment._(name, bytes.length, base64Encode(bytes));

  static Future<NoteAttachment> write(String name, Uint8List bytes, BinaryWriter writer) async =>
      NoteAttachment._(name, bytes.length, await writer(bytes));

  static NoteAttachment? fromAttributes(Map<dynamic, dynamic> attributes) {
    final name = attributes['name'];
    final size = attributes['size'];
    final bytes = attributes['bytes'];
    if (name is! String || name.isEmpty || size is! int || size < 0 || bytes is! String) {
      return null;
    }
    return NoteAttachment._(name, size, bytes);
  }

  final String name;
  final int size;
  final String encodedBytes;

  Map<String, Object?> toAttributes() => {'name': name, 'size': size, 'bytes': encodedBytes};

  Future<Uint8List> load(BinaryResolver binaries) async {
    final bytes = await binaries.loadBinary(encodedBytes);
    if (bytes == null) throw const FormatException('Attachment data is unavailable');
    if (bytes.length != size) throw const FormatException('Attachment size does not match');
    return bytes;
  }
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

/// The first photo value in the document, for list thumbnails.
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

/// True when a checklist item in the document is ticked.
bool hasCheckedItems(Map<String, Object?> document) => _anyNode(document, _isChecked);

/// A copy of [document] with every checklist item unticked.
Map<String, Object?> uncheckAll(Map<String, Object?> document) {
  final copy = _deepCopy(document);
  void visit(Object? node) {
    if (node is! Map) return;
    final data = node['data'];
    if (node['type'] == 'todo_list' && data is Map) data['checked'] = false;
    final children = node['children'];
    if (children is List) children.forEach(visit);
  }

  visit(copy['document']);
  return copy;
}

/// A copy of [document] where, in each run of checklist lines, the ticked
/// items move below the unticked ones. Each item keeps its nested lines.
Map<String, Object?> moveCheckedToBottom(Map<String, Object?> document) {
  final copy = _deepCopy(document);
  void visit(Object? node) {
    if (node is! Map) return;
    final children = node['children'];
    if (children is! List) return;
    final sorted = <Object?>[];
    var run = <Object?>[];
    void flush() {
      sorted
        ..addAll(run.where((n) => !_isChecked(n as Map)))
        ..addAll(run.where((n) => _isChecked(n as Map)));
      run = [];
    }

    for (final child in children) {
      if (child is Map && child['type'] == 'todo_list') {
        run.add(child);
      } else {
        flush();
        sorted.add(child);
      }
      visit(child);
    }
    flush();
    node['children'] = sorted;
  }

  visit(copy['document']);
  return copy;
}

bool _isChecked(Map node) {
  final data = node['data'];
  return node['type'] == 'todo_list' && data is Map && data['checked'] == true;
}

Map<String, Object?> _deepCopy(Map<String, Object?> document) =>
    (jsonDecode(jsonEncode(document)) as Map).cast<String, Object?>();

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
