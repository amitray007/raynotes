import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/widgets/note_photo_image.dart';

void main() {
  test('equal photos share one image cache key, different photos do not', () async {
    const config = ImageConfiguration.empty;
    final text = 'data:image/png;base64,${'A' * 400}';
    // A copy with equal content but a different String instance, as after a
    // note is read from storage again.
    final copy = String.fromCharCodes(text.codeUnits);
    expect(identical(text, copy), isFalse);

    final a = await DataUrlImage(text).obtainKey(config);
    final b = await DataUrlImage(copy).obtainKey(config);
    final other = await DataUrlImage('${text}B').obtainKey(config);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(other));
  });

  test('blob image cache keys use the canonical id', () async {
    const config = ImageConfiguration.empty;
    final key = await DataUrlImage('rnblob:${'a' * 64}').obtainKey(config);
    expect(await DataUrlImage('rnblob:${'A' * 64}').obtainKey(config), key);
    expect(await DataUrlImage('rnblob:${'b' * 64}').obtainKey(config), isNot(key));
  });
}
