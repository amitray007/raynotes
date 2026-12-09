import 'dart:convert';
import 'dart:typed_data';

/// A content hash or the bytes stored inline in an older document.
class BinaryRef {
  const BinaryRef._({this.id, this.inlineBytes});

  static const prefix = 'rnblob:';
  static final _hexId = RegExp(r'^[0-9a-fA-F]{64}$');

  final String? id;
  final Uint8List? inlineBytes;

  bool get isBlob => id != null;

  /// Reads a reference without decoding inline data.
  static String? idOf(String value) {
    if (value.length != prefix.length + 64 || !value.startsWith(prefix)) return null;
    final id = value.substring(prefix.length);
    return _hexId.hasMatch(id) ? id.toLowerCase() : null;
  }

  static BinaryRef? parse(String value) {
    if (value.startsWith(prefix)) {
      final id = idOf(value);
      return id == null ? null : BinaryRef._(id: id);
    }
    try {
      final bytes = value.startsWith('data:')
          ? UriData.parse(value).contentAsBytes()
          : base64Decode(value);
      return BinaryRef._(inlineBytes: bytes);
    } on FormatException {
      return null;
    }
  }
}
