import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_ref.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/document_binaries.dart';
import 'package:raynotes/data/note_content.dart';

import '../../support/test_blobs.dart';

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

  test('clear writers follow the blob writes build flag', () async {
    const disabled = String.fromEnvironment('RAYNOTES_BLOB_WRITES') == 'false';
    expect(blobWritesEnabled, !disabled);
    final bytes = Uint8List.fromList([0, 17, 255]);
    final blobs = await openTestBlobs();
    final resolver = BinaryResolver(store: Future.value(blobs));
    await expectWrittenBinary(await resolver.storeBinary(bytes), blobs, bytes);
  });

  test('locked writers keep media inline while the blob store is available', () async {
    final bytes = Uint8List.fromList([0, 17, 255]);
    final blobs = await openTestBlobs();
    final resolver = BinaryResolver(store: Future.value(blobs));
    final value = await resolver.storeBinary(bytes, inline: true);
    await expectWrittenBinary(value, blobs, bytes, inline: true);
  });

  test('writers preserve inline bytes if opening the blob store fails', () async {
    final opening = Completer<BlobStore?>();
    final resolver = BinaryResolver(store: opening.future);
    // Attach a listener regardless of whether writes are compiled in.
    final ignored = opening.future.catchError((Object _) => null);
    final value = resolver.storeBinary(Uint8List.fromList([0, 17, 255]));
    opening.completeError(StateError('blob store unavailable'));
    await ignored;
    expect(await value, 'ABH/');
  });

  test('successive saves reuse extraction for the same editor strings', () async {
    final blobs = await openTestBlobs();
    final cache = InlineBlobCache();
    final firstPhoto = String.fromCharCodes('aGVsbG8='.codeUnits);
    final secondPhoto = String.fromCharCodes('AQID'.codeUnits);
    var writes = 0;
    Future<String> write(Uint8List bytes) async {
      writes++;
      return blobs.put(bytes);
    }

    Map<String, Object?> document(String text, Iterable<String> photos) {
      final doc = noteDocumentFromLines([text]);
      final page = doc['document'] as Map;
      page['children'] = [
        ...page['children'] as List,
        for (final photo in photos)
          {
            'type': 'image',
            'data': {'url': photo},
          },
      ];
      return doc;
    }

    final initial = await replaceInlineNoteBlobs(
      document('Before', [firstPhoto]),
      write,
      cache: cache,
    );
    expect(noteBlobIds(initial), {_helloId});
    final edited = await replaceInlineNoteBlobs(
      document('After', [firstPhoto, secondPhoto]),
      write,
      cache: cache,
    );
    final saved = await replaceInlineNoteBlobs(
      document('Again', [firstPhoto, secondPhoto]),
      write,
      cache: cache,
    );
    expect(writes, 2);
    expect(noteBlobIds(saved), noteBlobIds(edited));
    expect(documentLines(saved), ['Again']);
    expect(cache.blobIds, unorderedEquals(noteBlobIds(saved)));

    await replaceInlineNoteBlobs(document('Removed', [secondPhoto]), write, cache: cache);
    expect(writes, 2);
    expect(cache.blobIds, unorderedEquals(noteBlobIds(saved).difference({_helloId})));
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
