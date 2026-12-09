import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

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
