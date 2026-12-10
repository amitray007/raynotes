import 'dart:typed_data';

String? webAttachmentPreviewType(String name) => null;

String? webAttachmentPlaybackType(String name) => null;

Future<void> openWebAttachment(
  String name,
  String mimeType,
  Future<Uint8List> loading,
  bool Function() canShow,
) => throw UnsupportedError('Web only');

void closeWebAttachments() {}

void downloadAttachment(String name, Uint8List bytes) => throw UnsupportedError('Web only');

void releasePickedAttachment(Uri uri) => throw UnsupportedError('Web only');
