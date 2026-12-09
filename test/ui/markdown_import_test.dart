import 'dart:convert';
import 'dart:typed_data';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/ui/note_sharing.dart';
import 'package:raynotes/ui/editor/editor_commands.dart';
import 'package:raynotes/ui/editor/markdown.dart';
import 'package:raynotes/ui/editor/markdown_import.dart';

import '../support/test_blobs.dart';

const sample = '''# Trip plan
Some **bold**, _italic_, ~~old~~ and `code` with a [link](https://x.org).
## Packing
- [ ] Passport
- [x] Charger
* Socks
- Hat
	- nested dash
1. First
2. Second
> Pack light
`let x = 1`
---''';

List<Node> nodes(Map<String, Object?> doc) =>
    Document.fromJson(Map<String, dynamic>.from(doc)).root.children;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Markdown becomes headings, lists, checklists, quotes and Monostyled', () async {
    final blocks = nodes(await markdownToNote(sample));
    expect(blocks.map((n) => n.type), [
      'heading',
      'paragraph',
      'heading',
      'todo_list',
      'todo_list',
      'bulleted_list',
      'bulleted_list',
      'numbered_list',
      'numbered_list',
      'quote',
      'paragraph',
      'divider',
    ]);
    expect(blocks[0].attributes['level'], 1);
    expect(blocks[3].attributes['checked'], false);
    expect(blocks[4].attributes['checked'], true);
    expect(blocks[5].attributes[dashedKey], isNull);
    expect(blocks[6].attributes[dashedKey], true);
    expect(blocks[10].attributes[monostyledKey], true);
    expect(blocks[10].delta!.toPlainText(), 'let x = 1');
    final nested = blocks[6].children.single;
    expect(nested.attributes[dashedKey], true);
    expect(nested.delta!.toPlainText(), 'nested dash');
  });

  test('inline styles and links are kept', () async {
    final line = nodes(await markdownToNote(sample))[1].delta!.toList().cast<TextInsert>();
    Map<String, dynamic>? style(String text) => line.firstWhere((o) => o.text == text).attributes;
    expect(style('bold'), {'bold': true});
    expect(style('italic'), {'italic': true});
    expect(style('old'), {'strikethrough': true});
    expect(style('code'), {'code': true});
    expect(style('link'), {'href': 'https://x.org'});
  });

  test('fenced code becomes Monostyled lines', () async {
    final blocks = nodes(await markdownToNote('```dart\nfinal a = 1;\n\nb();\n```\nafter'));
    expect(blocks.map((n) => n.delta!.toPlainText()), ['final a = 1;', '', 'b();', 'after']);
    expect(blocks.take(3).every((n) => n.attributes[monostyledKey] == true), isTrue);
  });

  test('an empty file gives one empty line', () async {
    expect(nodes(await markdownToNote('')), hasLength(1));
  });

  test('Markdown import stores a data URL image', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final original = 'data:image/png;base64,${base64Encode(bytes)}';
    final blobs = await openTestBlobs();
    final binaries = BinaryResolver(store: Future.value(blobs));
    final document = await markdownToNote('![]($original)', binaries: binaries);
    final url = nodes(document).single.attributes[ImageBlockKeys.url] as String;
    await expectWrittenBinary(url, blobs, bytes);
    expect(await noteToMarkdown(document, binaries: binaries), startsWith('![](data:image/'));
  });

  test('Markdown import rejects an oversized data URL without writing a blob', () async {
    final encoded = base64Encode(Uint8List(25000001));
    final blobs = await openTestBlobs();
    final binaries = BinaryResolver(store: Future.value(blobs));
    await expectLater(
      markdownToNote('![](data:image/png;base64,$encoded)', binaries: binaries),
      throwsA(isA<BlobTooLarge>()),
    );
    expect(await blobs.list(), isEmpty);
  });

  test('Markdown export embeds 25 MB photos and uses a placeholder for missing photos', () async {
    final blobs = await openTestBlobs();
    final small = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    final ref = await blobs.put(small);
    final largeBytes = Uint8List(25000000)..setAll(0, small);
    final large = await blobs.put(largeBytes);
    final deleted = await blobs.put(Uint8List.fromList([1, 2, 3]));
    await blobs.delete(deleted);
    final document = Document(
      root: pageNode(
        children: [
          for (final url in [ref, large, deleted]) imageNode(url: url),
        ],
      ),
    ).toJson();
    final note = Note(
      id: 'photo',
      folderId: 'notes',
      document: document,
      title: 'Photos',
      preview: '',
      plainText: '',
      tags: const [],
      createdAt: 1,
      updatedAt: 1,
      editedAt: 1,
    );
    final file = await buildNotesExport(
      [note],
      ShareFormat.markdown,
      binaries: BinaryResolver(store: Future.value(blobs)),
    );
    final lines = utf8.decode(file.bytes).split('\n');
    expect(lines, hasLength(3));
    expect(lines.first, '![](data:image/png;base64,${base64Encode(small)})');
    expect(lines[1], startsWith('![](data:image/png;base64,'));
    final embedded = UriData.parse(lines[1].substring(4, lines[1].length - 1)).contentAsBytes();
    expect(embedded.length, largeBytes.length);
    expect(embedded.take(small.length), small);
    expect(lines[2], '[Photo]');
    final imported = await markdownToNote(
      lines[1],
      binaries: BinaryResolver(store: Future.value(blobs)),
    );
    expect(nodes(imported).single.attributes[ImageBlockKeys.url], large);
    expect(nodes(document).first.attributes[ImageBlockKeys.url], ref);
  });

  test('export then import gives the same document', () async {
    final first = await markdownToNote(sample);
    final markdown = await noteToMarkdown(first);
    final again = await markdownToNote(markdown);
    expect(again, first);
    expect(await noteToMarkdown(again), markdown);
  });
}
