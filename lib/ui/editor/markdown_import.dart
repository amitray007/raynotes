import 'package:appflowy_editor/appflowy_editor.dart';

import '../../data/blobs/binary_resolver.dart';
import '../../data/blobs/document_binaries.dart';
import 'editor_commands.dart';

/// Reads Markdown into a note document, the reverse of `noteToMarkdown`:
/// headings, bulleted, dashed, numbered and checklist items, quotes, rules,
/// photos, fenced code and a lone `code` line as Monostyled, and inline
/// bold, italic, strikethrough, underline, code and links.
Future<Map<String, Object?>> markdownToNote(
  String markdown, {
  BinaryResolver binaries = const BinaryResolver(),
}) async {
  final blocks = _Blocks();
  var fence = false;
  for (final raw in markdown.replaceAll('\r\n', '\n').split('\n')) {
    final line = raw.trimRight();
    if (line.trimLeft().startsWith('```')) {
      fence = !fence;
    } else if (fence) {
      blocks.add(0, _monostyled(line));
    } else if (line.trim().isNotEmpty) {
      final (depth, text) = _splitIndent(line);
      blocks.add(depth, _blockOf(text));
    }
  }
  final document = Document(
    root: pageNode(children: blocks.roots.isEmpty ? [paragraphNode()] : blocks.roots),
  );
  return extractNoteBlobs(
    Map<String, Object?>.from(document.toJson()),
    binaries,
    rejectOversized: true,
  );
}

/// Top-level blocks, with deeper ones attached to the nearest shallower block.
class _Blocks {
  final roots = <Node>[];
  final _lastAtDepth = <Node>[];

  void add(int depth, Node node) {
    final at = depth.clamp(0, _lastAtDepth.length);
    if (at == 0) {
      roots.add(node);
    } else {
      _lastAtDepth[at - 1].insert(node);
    }
    _lastAtDepth
      ..length = at
      ..add(node);
  }
}

/// A tab or two spaces is one level of nesting.
(int, String) _splitIndent(String line) {
  var depth = 0;
  var at = 0;
  while (at < line.length) {
    if (line[at] == '\t') {
      depth++;
      at++;
    } else if (line.startsWith('  ', at)) {
      depth++;
      at += 2;
    } else {
      break;
    }
  }
  return (depth, line.substring(at));
}

final _heading = RegExp(r'^(#{1,6})\s+(.*)$');
final _checklist = RegExp(r'^[-*+]\s+\[([ xX])\]\s?(.*)$');
final _dashed = RegExp(r'^-\s+(.*)$');
final _bulleted = RegExp(r'^[*+]\s+(.*)$');
final _numbered = RegExp(r'^\d+[.)]\s+(.*)$');
final _quote = RegExp(r'^>\s?(.*)$');
final _rule = RegExp(r'^(-{3,}|\*{3,}|_{3,})$');
final _photoEnd = RegExp(r'[)\s]');
final _codeLine = RegExp(r'^`([^`]+)`$');

Node _blockOf(String text) {
  RegExpMatch? m;
  if ((m = _heading.firstMatch(text)) != null) {
    return headingNode(level: m!.group(1)!.length, delta: _inline(m.group(2)!));
  }
  if (_rule.hasMatch(text)) return dividerNode();
  if (_photoUrl(text) case final url?) return imageNode(url: url);
  if ((m = _checklist.firstMatch(text)) != null) {
    return todoListNode(checked: m!.group(1) != ' ', delta: _inline(m.group(2)!));
  }
  if ((m = _dashed.firstMatch(text)) != null) {
    return bulletedListNode(delta: _inline(m!.group(1)!), attributes: {dashedKey: true});
  }
  if ((m = _bulleted.firstMatch(text)) != null) {
    return bulletedListNode(delta: _inline(m!.group(1)!));
  }
  if ((m = _numbered.firstMatch(text)) != null) {
    return numberedListNode(delta: _inline(m!.group(1)!));
  }
  if ((m = _quote.firstMatch(text)) != null) return quoteNode(delta: _inline(m!.group(1)!));
  if ((m = _codeLine.firstMatch(text)) != null) return _monostyled(m!.group(1)!);
  return paragraphNode(delta: _inline(text));
}

// Scan the URL without asking the regexp engine to backtrack through base64 data.
String? _photoUrl(String text) {
  if (!text.startsWith('![') || !text.endsWith(')')) return null;
  const prefix = '](data:image/';
  final altEnd = text.indexOf(']', 2);
  if (altEnd == -1 || !text.startsWith(prefix, altEnd)) return null;
  final payloadStart = altEnd + prefix.length;
  final end = text.length - 1;
  if (payloadStart >= end || text.indexOf(_photoEnd, payloadStart) != end) return null;
  return text.substring(altEnd + 2, end);
}

Node _monostyled(String text) =>
    paragraphNode(delta: Delta()..insert(text), attributes: {monostyledKey: true});

/// One alternative per inline style; the first group that matched names it.
final _inlineStyle = RegExp(
  r'`([^`]+)`'
  r'|\[([^\]]+)\]\(([^)\s]+)\)'
  r'|\*\*\*(.+?)\*\*\*'
  r'|\*\*(.+?)\*\*'
  r'|~~(.+?)~~'
  r'|<u>(.+?)</u>'
  r'|(?<![\w])_(.+?)_(?![\w])'
  r'|\*(.+?)\*',
);

Delta _inline(String text) {
  final delta = Delta();
  _writeInline(delta, text, const {});
  return delta;
}

void _writeInline(Delta delta, String text, Map<String, Object?> style) {
  void plain(String s) {
    if (s.isNotEmpty) delta.insert(s, attributes: style.isEmpty ? null : style);
  }

  var at = 0;
  for (final m in _inlineStyle.allMatches(text)) {
    plain(text.substring(at, m.start));
    at = m.end;
    if (m.group(1) != null) {
      delta.insert(m.group(1)!, attributes: {...style, 'code': true});
    } else if (m.group(2) != null) {
      _writeInline(delta, m.group(2)!, {...style, 'href': m.group(3)});
    } else if (m.group(4) != null) {
      _writeInline(delta, m.group(4)!, {...style, 'bold': true, 'italic': true});
    } else if (m.group(5) != null) {
      _writeInline(delta, m.group(5)!, {...style, 'bold': true});
    } else if (m.group(6) != null) {
      _writeInline(delta, m.group(6)!, {...style, 'strikethrough': true});
    } else if (m.group(7) != null) {
      _writeInline(delta, m.group(7)!, {...style, 'underline': true});
    } else {
      _writeInline(delta, (m.group(8) ?? m.group(9))!, {...style, 'italic': true});
    }
  }
  plain(text.substring(at));
}
