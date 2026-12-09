import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/note_content.dart';

Map<String, Object?> doc(List<Map<String, Object?>> children) => {
  'document': {'type': 'page', 'children': children},
};

Map<String, Object?> block(
  String type,
  String text, {
  List<Map<String, Object?>> children = const [],
}) => {
  'type': type,
  'data': {
    'delta': [
      {'insert': text},
    ],
  },
  'children': children,
};

void main() {
  test('title is the first non-empty line, preview the rest', () {
    final text = readNoteText(
      doc([
        block('heading', ''),
        block('heading', 'Groceries'),
        block('todo_list', 'Milk'),
        block('todo_list', 'Eggs'),
      ]),
    );
    expect(text.title, 'Groceries');
    expect(text.preview, 'Milk Eggs');
    expect(text.plainText, '\nGroceries\nMilk\nEggs');
  });

  test('editor saves keep exact body text and recompute tags in changed blocks', () {
    final cache = EditorNoteTextCache();
    final title = block('heading', '  Title #Work  ');
    final preview = block('paragraph', 'p' * 160);
    final before = doc([title, preview, block('paragraph', '#Old')]);
    final initial = readNoteText(before, editorCache: cache);
    expect(initial.preview, '${'p' * 159}…');
    expect(initial.plainText, '  Title #Work  \n${'p' * 160}\n#Old');
    expect(initial.tags, ['old', 'work']);

    final after = doc([
      title,
      preview,
      block('bulleted_list', '  ', children: [block('paragraph', '#NEW and word#ignored')]),
    ]);
    final edited = readNoteText(after, editorCache: cache);
    expect(edited.title, 'Title #Work');
    expect(edited.preview, initial.preview);
    expect(edited.plainText, '  Title #Work  \n${'p' * 160}\n  \n#NEW and word#ignored');
    expect(edited.tags, ['new', 'work']);
    expect(readNoteText(doc([title, preview]), editorCache: cache).preview, 'p' * 160);
  });

  test('nested blocks are read in document order', () {
    final lines = documentLines(
      doc([
        block('bulleted_list', 'Parent', children: [block('bulleted_list', 'Child')]),
        block('paragraph', 'After'),
      ]),
    );
    expect(lines, ['Parent', 'Child', 'After']);
  });

  test('tags are found, lowercased, unique and sorted', () {
    expect(extractTags('Plan #Work and #home, again #work. Not a#tag'), ['home', 'work']);
  });

  test('checklists are detected anywhere in the tree', () {
    expect(hasChecklist(doc([block('paragraph', 'a')])), isFalse);
    expect(
      hasChecklist(
        doc([
          block('bulleted_list', 'a', children: [block('todo_list', 'b')]),
        ]),
      ),
      isTrue,
    );
  });

  test('a new note starts with the requested style', () {
    final title = emptyNoteDocument();
    final body = emptyNoteDocument(headingLevel: null);
    final first = ((title['document'] as Map)['children'] as List).first as Map;
    final bodyFirst = ((body['document'] as Map)['children'] as List).first as Map;
    expect(first['type'], 'heading');
    expect((first['data'] as Map)['level'], 1);
    expect(bodyFirst['type'], 'paragraph');
    expect((bodyFirst['data'] as Map).containsKey('level'), isFalse);
  });

  test('long titles are clipped', () {
    final text = readNoteText(doc([block('paragraph', 'x' * 200)]));
    expect(text.title.length, 120);
    expect(text.title.endsWith('…'), isTrue);
  });

  test('the first photo is found for thumbnails', () {
    final withPhoto = doc([
      block('paragraph', 'Trip'),
      {
        'type': 'image',
        'data': {'url': 'AAAA'},
      },
      {
        'type': 'image',
        'data': {'url': 'BBBB'},
      },
    ]);
    expect(firstImage(withPhoto), 'AAAA');
    expect(firstImage(doc([block('paragraph', 'No photo')])), isNull);
  });

  test('overview counts graphemes, words and nested checklist states', () {
    final overview = readNoteOverview(
      doc([
        block('heading', 'Two words'),
        block(
          'todo_list',
          'Café ☕',
          children: [
            block('todo_list', 'Done')
              ..['data'] = {
                'checked': true,
                'delta': [
                  {'insert': 'Done'},
                ],
              },
          ],
        ),
      ]),
    );
    expect(overview.words, 4);
    expect(overview.characters, 21);
    expect(overview.openTasks, 1);
    expect(overview.completedTasks, 1);
    expect(overview.readingMinutes, 1);
    expect(readNoteOverview(doc([])).readingMinutes, 0);
    expect(
      readNoteOverview(doc([block('paragraph', List.filled(226, 'word').join(' '))]))
          .readingMinutes,
      2,
    );
  });

  test('attachment attributes round-trip through JSON without decoding on read', () async {
    const binaries = BinaryResolver();
    final original = NoteAttachment.fromBytes('a file.dat', [0, 17, 255]);
    final attrs = jsonDecode(jsonEncode(original.toAttributes())) as Map;
    final attachment = NoteAttachment.fromAttributes(attrs)!;
    expect(attachment.name, 'a file.dat');
    expect(attachment.size, 3);
    expect(await attachment.load(binaries), [0, 17, 255]);
    expect(NoteAttachment.fromAttributes({...attrs, 'size': -1}), isNull);
    await expectLater(
      NoteAttachment.fromAttributes({...attrs, 'size': 2})!.load(binaries),
      throwsFormatException,
    );
    expect(await NoteAttachment.fromBytes('empty', []).load(binaries), isEmpty);
  });

  group('checklists', () {
    Map<String, Object?> item(String text, bool checked) => block('todo_list', text)
      ..['data'] = {
        'checked': checked,
        'delta': [
          {'insert': text},
        ],
      };
    List<String> lines(Map<String, Object?> d) => documentLines(d);

    final list = doc([
      block('heading', 'Groceries'),
      item('Milk', true),
      item('Eggs', false),
      item('Bread', true),
      item('Basil', false),
      block('paragraph', 'Party'),
      item('Cake', true),
      item('Candles', false),
    ]);

    test('move checked items to the bottom of each run', () {
      expect(lines(moveCheckedToBottom(list)), [
        'Groceries',
        'Eggs',
        'Basil',
        'Milk',
        'Bread',
        'Party',
        'Candles',
        'Cake',
      ]);
      expect(lines(list).take(3), ['Groceries', 'Milk', 'Eggs'], reason: 'input is not changed');
    });

    test('uncheck all', () {
      expect(hasCheckedItems(list), isTrue);
      expect(hasCheckedItems(uncheckAll(list)), isFalse);
      expect(hasCheckedItems(list), isTrue, reason: 'input is not changed');
    });
  });
}
