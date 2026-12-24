import 'package:flutter/painting.dart';

/// Part of a block's text, drawn by [build].
typedef SpanPart = ({int start, int end, InlineSpan Function(String text) build});

/// Splits [span], which starts at [offset] in its block, so each of [parts]
/// draws its own text. [parts] are in order and do not overlap.
InlineSpan splitSpan(TextSpan span, int offset, Iterable<SpanPart> parts) {
  final text = span.text;
  if (text == null) return span;
  final children = <InlineSpan>[];
  var at = 0;
  for (final part in parts) {
    if (part.start >= offset + text.length) break;
    if (part.end <= offset) continue;
    final from = (part.start - offset).clamp(0, text.length);
    final to = (part.end - offset).clamp(0, text.length);
    if (from > at) children.add(TextSpan(text: text.substring(at, from)));
    children.add(part.build(text.substring(from, to)));
    at = to;
  }
  if (children.isEmpty) return span;
  if (at < text.length) children.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: span.style, recognizer: span.recognizer, children: children);
}
