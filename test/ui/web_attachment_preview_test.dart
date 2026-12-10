@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/platform/attachment_web.dart';

void main() {
  test('common raster images preview and other file types download', () {
    expect(webAttachmentPreviewType('Photo.PNG'), 'image/png');
    expect(webAttachmentPreviewType('Photo.jpg'), 'image/jpeg');
    expect(webAttachmentPreviewType('Vector.svg'), isNull);
    expect(webAttachmentPreviewType('Page.html'), isNull);
    expect(webAttachmentPreviewType('Recording.wav'), isNull);
  });
}
