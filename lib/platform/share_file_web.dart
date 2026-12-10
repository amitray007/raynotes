import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

bool get webShareNeedsGesture {
  final navigator = web.window.navigator;
  return navigator.has('userActivation') && !navigator.userActivation.isActive;
}

Future<bool?> Function()? prepareWebFileShare(
  String name,
  String mimeType,
  Uint8List bytes, {
  String? subject,
}) {
  final navigator = web.window.navigator;
  if (!navigator.has('share') || !navigator.has('canShare')) return null;
  final file = web.File([bytes.toJS].toJS, name, web.FilePropertyBag(type: mimeType));
  final data = web.ShareData(title: subject ?? name, files: [file].toJS);
  try {
    if (!navigator.canShare(data)) return null;
  } catch (_) {
    return null;
  }
  return () async {
    try {
      await navigator.share(data).toDart;
      return true;
    } catch (error) {
      if (error.isA<web.DOMException>()) {
        if ((error as web.DOMException).name == 'AbortError') return false;
      }
      return null;
    }
  };
}
