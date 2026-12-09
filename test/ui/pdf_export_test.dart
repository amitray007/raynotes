import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/ui/editor/markdown_import.dart';
import 'package:raynotes/ui/editor/pdf_export.dart';
import 'package:raynotes/ui/note_sharing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a note becomes a PDF', () async {
    final document = await markdownToNote('''# Trip plan
Some **bold**, _italic_ and `code` with a [link](https://x.org).
- [ ] Passport
- [x] Charger
1. First
> Pack light
`let x = 1`
---
- Hat
	- nested dash''');
    final bytes = await noteToPdf(document);
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(2000));
  });

  test('an empty note still makes a PDF', () async {
    final bytes = await noteToPdf(await markdownToNote(''));
    expect(ascii.decode(bytes.sublist(0, 4)), '%PDF');
  });

  test('a photo stored by reference is embedded in the PDF', () async {
    final support = await Directory.systemTemp.createTemp('raynotes-blob-pdf-');
    addTearDown(() => support.delete(recursive: true));
    final blobs = await FileBlobStore.open(support);
    final ref = await blobs.put(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg==',
      ),
    );
    final document = {
      'document': {
        'type': 'page',
        'children': [
          {
            'type': 'image',
            'data': {'url': ref},
          },
        ],
      },
    };

    final bytes = await noteToPdf(document, binaries: BinaryResolver(store: Future.value(blobs)));
    expect(latin1.decode(bytes), matches(RegExp(r'/Subtype\s*/Image')));
  });

  test('file names drop path characters', () {
    expect(fileNameFor('a/b: c?'), 'a b  c');
    expect(fileNameFor('  '), 'Note');
  });
}
