@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/platform/share_file_web.dart';
import 'package:web/web.dart' as web;

void main() {
  final navigator = web.window.navigator;
  final bytes = Uint8List.fromList([1, 2, 3]);

  tearDown(() {
    navigator.delete('canShare'.toJS);
    navigator.delete('share'.toJS);
  });

  void stub({bool canShare = true, String? error, void Function(web.ShareData)? inspectShare}) {
    navigator['canShare'] = ((web.ShareData _) => canShare.toJS).toJS;
    navigator['share'] = ((web.ShareData data) {
      inspectShare?.call(data);
      return (error == null
              ? Future<JSAny?>.value()
              : Future<JSAny?>.error(web.DOMException('', error)))
          .toJS;
    }).toJS;
  }

  test('unsupported file sharing offers the download fallback', () {
    stub(canShare: false);
    expect(prepareWebFileShare('Note.pdf', 'application/pdf', bytes), isNull);
  });

  test('shares the same named file and MIME type with the system', () async {
    stub(
      inspectShare: (data) {
        final file = data.files.toDart.single;
        expect(data.title, 'My note');
        expect(file.name, 'Note.pdf');
        expect(file.type, 'application/pdf');
        expect(file.size, 3);
      },
    );
    final share = prepareWebFileShare('Note.pdf', 'application/pdf', bytes, subject: 'My note')!;
    expect(await share(), isTrue);
  });

  test('canceling a share suppresses download and other errors allow it', () async {
    stub(error: 'AbortError');
    expect(await prepareWebFileShare('Note.pdf', 'application/pdf', bytes)!(), isFalse);
    stub(error: 'NotAllowedError');
    expect(await prepareWebFileShare('Note.pdf', 'application/pdf', bytes)!(), isNull);
  });
}
