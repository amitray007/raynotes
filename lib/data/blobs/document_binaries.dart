import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kIsWeb;

import '../note_content.dart';
import 'binary_ref.dart';
import 'binary_resolver.dart';
import 'blob_store.dart';

Set<String> noteBlobIds(Map<String, Object?> document) => {
  for (final (data, key) in _binaryFields(document)) ?BinaryRef.idOf(data[key] as String),
};

/// Keeps sealed notes independent of the clear blob store.
Future<Map<String, Object?>> inlineNoteBlobs(
  Map<String, Object?> document,
  BinaryResolver binaries,
) => _replaceBinaries(document, (value) async {
  if (!value.startsWith(BinaryRef.prefix)) return value;
  final bytes = await binaries.loadBinary(value);
  if (bytes == null) throw const FormatException('Note media is unavailable');
  return base64Encode(bytes);
});

/// Remembers extracted media for the inline strings still in an open editor.
class InlineBlobCache {
  Map<String, String> _references = Map.identity();

  Iterable<String> get blobIds => _references.values.map((ref) => BinaryRef.idOf(ref)!);
}

/// Extracts media when a note becomes clear again. Inline data remains valid
/// when the blob store cannot accept it.
Future<Map<String, Object?>> extractNoteBlobs(
  Map<String, Object?> document,
  BinaryResolver binaries, {
  bool rejectOversized = false,
  InlineBlobCache? cache,
}) async {
  if (!blobWritesEnabled && !rejectOversized) return document;
  return replaceInlineNoteBlobs(
    document,
    binaries.storeBinary,
    rejectOversized: rejectOversized,
    cache: cache,
  );
}

bool mayHaveInlineNoteBlobs(Map<String, Object?> document) => _binaryFields(document).any((field) {
  final (data, key) = field;
  return !(data[key] as String).startsWith(BinaryRef.prefix);
});

Uint8List? _inlineBytes(String value) => BinaryRef.parse(value)?.inlineBytes;

Future<Map<String, Object?>> replaceInlineNoteBlobs(
  Map<String, Object?> document,
  BinaryWriter write, {
  bool rejectOversized = false,
  bool decodeInBackground = false,
  InlineBlobCache? cache,
}) async {
  final current = cache == null ? null : Map<String, String>.identity();
  final extracted = await _replaceBinaries(document, (value) async {
    if (cache?._references[value] case final ref?) {
      current![value] = ref;
      return ref;
    }
    final bytes = decodeInBackground && !kIsWeb && value.length >= 1024 * 1024
        ? await compute(_inlineBytes, value, debugLabel: 'Decode legacy note media')
        : _inlineBytes(value);
    if (bytes == null) return value;
    if (bytes.length > maxBlobBytes) {
      if (rejectOversized) throw const BlobTooLarge();
      // Keep existing oversized media readable when migrating or unlocking.
      return value;
    }
    final stored = await write(bytes);
    if (BinaryRef.idOf(stored) == null) return value;
    current?[value] = stored;
    return stored;
  });
  if (cache != null) cache._references = current!;
  return extracted;
}

Future<Map<String, Object?>> _replaceBinaries(
  Map<String, Object?> document,
  Future<String> Function(String) replace,
) async {
  final replacements = Map<String, String>.identity();
  for (final (data, key) in _binaryFields(document)) {
    final value = data[key] as String;
    if (!replacements.containsKey(value)) replacements[value] = await replace(value);
  }
  if (replacements.entries.every((entry) => entry.key == entry.value)) return document;
  final copy = _copyDocumentValue(document) as Map<String, Object?>;
  for (final (data, key) in _binaryFields(copy)) {
    data[key] = replacements[data[key]];
  }
  return copy;
}

Object? _copyDocumentValue(Object? value) => switch (value) {
  Map() => <String, Object?>{
    for (final entry in value.entries) entry.key as String: _copyDocumentValue(entry.value),
  },
  List() => value.map(_copyDocumentValue).toList(),
  _ => value,
};

Iterable<(Map, String)> _binaryFields(Map<String, Object?> document) sync* {
  final root = document['document'];
  if (root is! Map) return;
  final data = root['data'];
  if (data is Map) {
    if (data[pageCoverAttribute] is String) yield (data, pageCoverAttribute);
    if (data[pagePhotoAttribute] case final Map photo) {
      for (final key in ['source', 'blurred']) {
        if (photo[key] is String) yield (photo, key);
      }
    }
  }
  yield* _blockFields(root);
}

Iterable<(Map, String)> _blockFields(Map node) sync* {
  final field = switch (node['type']) {
    'image' => 'url',
    attachmentBlockType => 'bytes',
    _ => null,
  };
  final data = node['data'];
  if (field != null && data is Map && data[field] is String) yield (data, field);
  if (node['children'] case final List children) {
    for (final child in children.whereType<Map>()) {
      yield* _blockFields(child);
    }
  }
}
