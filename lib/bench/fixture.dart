import 'package:appflowy_editor/appflowy_editor.dart';

import '../data/models.dart';
import '../data/note_content.dart';
import '../data/store.dart';
import 'photos.dart';

const desktopEditorBench = bool.fromEnvironment('RAYNOTES_BENCH_DESKTOP_EDITOR');
const benchNoteCount = desktopEditorBench ? 2000 : 300;
const benchFolderCount = 20;
const benchLongNoteId = 'bench-note-0';
const _fixtureVersionKey = desktopEditorBench
    ? 'bench.fixture.desktop-editor.v1'
    : 'bench.fixture.v1';
const _timestamp = 1764547200000;
const _longCount = 5;
const _paragraph =
    'The trail climbs through pine trees and opens onto a granite ridge. '
    'The group stops for water above the valley while clouds drift behind the hills. '
    'We mark the junction on the map and check the weather for the return walk.';

Future<bool> seedBench(NotesStore store) async {
  if (await store.readMeta<bool>(_fixtureVersionKey) == true) return false;
  await store.mergeBackup(
    folders: [
      for (var i = 1; i < benchFolderCount; i++)
        Folder(
          id: _folderId(i),
          name: 'Field Notes ${i.toString().padLeft(2, '0')}',
          createdAt: _timestamp,
          updatedAt: _timestamp,
        ),
    ],
    notes: [for (var i = 0; i < benchNoteCount; i++) _note(i)],
    settings: {_fixtureVersionKey: true},
  );
  return true;
}

String _folderId(int index) => index == 0 ? defaultFolderId : 'bench-folder-$index';

Note _note(int index) {
  final date = _timestamp - index * 1000;
  final document = desktopEditorBench
      ? _editorDocument(index)
      : index < _longCount
      ? _longDocument(index)
      : noteDocumentFromLines([
          'Field report ${index.toString().padLeft(3, '0')}',
          _paragraph,
          '#fieldwork #route${index % benchFolderCount}',
        ]);
  final text = readNoteText(document);
  return Note(
    id: 'bench-note-$index',
    folderId: _folderId(index % benchFolderCount),
    document: document,
    title: text.title,
    preview: text.preview,
    plainText: text.plainText,
    tags: text.tags,
    createdAt: date,
    updatedAt: date,
    editedAt: date,
    pinned: index < 3,
  );
}

Map<String, Object?> _longDocument(int index) => {
  'document': {
    'type': 'page',
    'children': [
      _textBlock('heading', 'Expedition journal ${index + 1}', {'level': 1}),
      for (var section = 0; section < 10; section++) ...[
        _textBlock('heading', 'Route segment ${section + 1}', {'level': 2}),
        for (var i = 0; i < 5; i++) _textBlock('paragraph', _paragraph),
        _textBlock('todo_list', 'Check the route', {'checked': section.isEven}),
        _textBlock('todo_list', 'Pack water and a headlamp', {'checked': false}),
        if (section < benchPhotos.length)
          {
            'type': 'image',
            'data': {'url': benchPhotos[(index + section) % benchPhotos.length]},
          },
      ],
    ],
  },
};

Map<String, Object?> _textBlock(String type, String text, [Map<String, Object?> data = const {}]) =>
    {
      'type': type,
      'data': {
        ...data,
        'delta': [
          {'insert': text},
        ],
      },
    };

Map<String, Object?> _editorDocument(int index) {
  final title = 'Editor fixture $index';
  if (index > 2) return noteDocumentFromLines([title, _paragraph]);
  final longText = (_paragraph * 250).substring(0, 50000);
  return Document(
    root: Node(
      type: 'page',
      children: [
        paragraphNode(text: title),
        if (index == 0) ...[
          paragraphNode(text: _paragraph),
          todoListNode(text: 'Check the route', checked: false),
          TableNode.fromList([
            ['North', 'South'],
            ['East', 'West'],
          ]).node,
        ],
        if (index == 1)
          for (var offset = 0; offset < 50000; offset += 200)
            paragraphNode(text: longText.substring(offset, offset + 200)),
        if (index == 2) paragraphNode(text: longText),
      ],
    ),
  ).toJson();
}
