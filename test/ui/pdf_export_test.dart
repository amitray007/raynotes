import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/editor/markdown_import.dart';
import 'package:raynotes/ui/editor/pdf_export.dart';
import 'package:raynotes/ui/note_sharing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a note becomes a PDF', () async {
    final document = markdownToNote('''# Trip plan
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
    final bytes = await noteToPdf(markdownToNote(''));
    expect(ascii.decode(bytes.sublist(0, 4)), '%PDF');
  });

  test('file names drop path characters', () {
    expect(fileNameFor('a/b: c?'), 'a b  c');
    expect(fileNameFor('  '), 'Note');
  });
}
