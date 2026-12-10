import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:mime/mime.dart';
import 'package:web/web.dart' as web;

final _previewTabs = <web.Window, String?>{};
Timer? _checkTabs;

String? webAttachmentPreviewType(String name) {
  final type = lookupMimeType(name);
  // SVG can run scripts when it is opened as a document.
  return switch (type) {
    'application/pdf' when web.window.navigator.has('pdfViewerEnabled') =>
      web.window.navigator.pdfViewerEnabled ? type : null,
    'application/pdf' ||
    'image/avif' ||
    'image/bmp' ||
    'image/gif' ||
    'image/jpeg' ||
    'image/png' ||
    'image/webp' => type,
    _ => null,
  };
}

String? webAttachmentPlaybackType(String name) {
  final type = switch (lookupMimeType(name)) {
    'video/webm' => 'audio/webm',
    final String type when type.startsWith('audio/') => type,
    _ => null,
  };
  return type != null && web.HTMLAudioElement().canPlayType(type).isNotEmpty ? type : null;
}

Future<void> openWebAttachment(
  String name,
  String mimeType,
  Future<Uint8List> loading,
  bool Function() canShow,
) async {
  // Reserve the tab on the click, before the blob is read from storage or sync.
  final tab = web.window.open('about:blank', '_blank');
  if (tab == null) {
    final bytes = await loading;
    if (canShow()) downloadAttachment(name, bytes);
    return;
  }
  tab.opener = null;
  tab.document.title = name;
  _previewTabs[tab] = null;
  _checkTabs ??= Timer.periodic(const Duration(seconds: 2), (_) {
    for (final tab in _previewTabs.keys.toList()) {
      if (tab.closed) _closePreview(tab);
    }
  });
  try {
    final bytes = await loading;
    if (tab.closed || !canShow()) {
      _closePreview(tab);
      return;
    }
    final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
    final url = web.URL.createObjectURL(blob);
    _previewTabs[tab] = url;
    tab.location.replace(url);
  } catch (_) {
    _closePreview(tab);
    rethrow;
  }
}

void _closePreview(web.Window tab) {
  final url = _previewTabs.remove(tab);
  if (url != null) web.URL.revokeObjectURL(url);
  if (!tab.closed) tab.close();
  if (_previewTabs.isEmpty) {
    _checkTabs?.cancel();
    _checkTabs = null;
  }
}

void closeWebAttachments() {
  for (final tab in _previewTabs.keys.toList()) {
    _closePreview(tab);
  }
}

// file_picker requires an extension for web saves. Attachments can have any name.
void downloadAttachment(String name, Uint8List bytes) {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: 'application/octet-stream'));
  final url = web.URL.createObjectURL(blob);
  try {
    web.HTMLAnchorElement()
      ..href = url
      ..download = name
      ..click();
  } finally {
    web.URL.revokeObjectURL(url);
  }
}

void releasePickedAttachment(Uri uri) {
  // The web picker leaves each picked file available through a blob URL.
  if (uri.scheme == 'blob') web.URL.revokeObjectURL(uri.toString());
}
