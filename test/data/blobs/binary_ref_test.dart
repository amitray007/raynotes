import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_ref.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store.dart';

const _helloId = '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';

void main() {
  test('parses a SHA-256 reference without decoding inline bytes', () {
    final ref = BinaryRef.parse('rnblob:${_helloId.toUpperCase()}')!;
    expect(ref.isBlob, isTrue);
    expect(ref.id, _helloId);
    expect(ref.inlineBytes, isNull);
  });

  test('parses raw base64, base64 data URLs and percent-encoded data URLs', () {
    for (final value in [
      'aGVsbG8=',
      'data:text/plain;base64,aGVsbG8=',
      'data:text/plain,hell%6f',
    ]) {
      final ref = BinaryRef.parse(value)!;
      expect(ref.isBlob, isFalse);
      expect(ref.id, isNull);
      expect(ref.inlineBytes, 'hello'.codeUnits);
    }
    expect(BinaryRef.parse('')?.inlineBytes, isEmpty);
  });

  test('rejects malformed references and invalid inline data', () {
    for (final value in [
      'rnblob:../$_helloId',
      'rnblob:${_helloId.substring(1)}',
      'rnblob:${_helloId.substring(1)}x',
      'rnblob:$_helloId\n',
      'data:text/plain;base64,%zz',
      '%%%invalid',
    ]) {
      expect(BinaryRef.parse(value), isNull, reason: value);
    }
  });

  test('inline bytes are available while the store opens', () async {
    final opening = Completer<BlobStore?>();
    final resolver = BinaryResolver(store: opening.future);
    final missing = resolver.loadBinary('rnblob:$_helloId');

    expect(await resolver.loadBinary('aGVsbG8='), 'hello'.codeUnits);
    opening.complete(null);
    expect(await missing, isNull);
  });
}
