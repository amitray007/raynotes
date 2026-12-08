import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:raynotes/ui/editor/note_options.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cover downloads support direct links and relative webpage preview images', () async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg==',
    );
    final client = MockClient(
      (request) async => switch (request.url.path) {
        '/page' => http.Response(
          '<base href="/assets/"><meta content="cover.png" property="og:image">',
          200,
        ),
        '/assets/cover.png' => http.Response.bytes(png, 200),
        _ => http.Response('<html></html>', 200),
      },
    );
    expect(await fetchCoverImage('https://example.org/page', webpage: true, client: client), png);
    expect(
      await fetchCoverImage('https://example.org/assets/cover.png', webpage: false, client: client),
      png,
    );
    await expectLater(
      fetchCoverImage('https://example.org/empty', webpage: true, client: client),
      throwsFormatException,
    );
    await expectLater(
      fetchCoverImage('file:///some-file', webpage: false, client: client),
      throwsFormatException,
    );
  });
}
