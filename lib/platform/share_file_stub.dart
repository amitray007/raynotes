import 'dart:typed_data';

bool get webShareNeedsGesture => false;

Future<bool?> Function()? prepareWebFileShare(
  String name,
  String mimeType,
  Uint8List bytes, {
  String? subject,
}) => null;
