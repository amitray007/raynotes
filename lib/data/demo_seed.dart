import 'store.dart';

/// Sample notes for screenshots and demos. Runs only when the app is built
/// with `--dart-define=RAYNOTES_DEMO=true` and the store has no notes yet.
const demoMode = bool.fromEnvironment('RAYNOTES_DEMO');

Future<void> seedDemoNotes(NotesStore store) async {
  if (!demoMode || (await store.watchNotes().first).isNotEmpty) return;
  final work = await store.createFolder('Work');
  await store.createFolder('Recipes');
  final groceries = await store.createNote(
    document: _doc([
      _heading('Groceries', 1),
      _todo('Oat milk', checked: true),
      _todo('Eggs', checked: true),
      _todo('Sourdough'),
      _todo('Basil'),
      _paragraph('#home'),
    ]),
  );
  await store.setPinned(groceries.id, true);
  await store.createNote(
    folderId: work.id,
    document: _doc([
      _heading('Q1 planning', 1),
      _paragraph('Goals for the quarter and who owns each one.'),
      _heading('Goals', 2),
      _bullet('Ship the sync server'),
      _bullet('Cut cold start below 400 ms'),
      _divider(),
      _heading('Notes', 3),
      _paragraph('Review on Friday with the team. #work'),
    ]),
  );
  // Mirrors the iOS 27 Notes reference frames, for side-by-side visual checks.
  await store.createNote(
    folderId: work.id,
    document: _doc([
      _heading('Apple 2026 WWDC software announcements', 1),
      _paragraph(''),
      _heading('General', 2),
      _paragraph('macOS “Golden Gate”'),
      _paragraph('Liquid Glass tints (?) content behind it more'),
      _paragraph('New app icons'),
      _paragraph('Everything is faster, apparently'),
      _paragraph('New Spotlight and search index'),
      _paragraph(''),
      _heading('Siri / Apple Intelligence', 2),
      _paragraph('Apple’s angle: helpful, intuitive AI that isn’t rushing ahead'),
      _paragraph('“AI must be centered around you”'),
      _heading('Follow-ups', 3),
      _todo('Watch the State of the Union', checked: true),
      _todo('Try the new Notes links'),
      _bullet('Section links'),
      _bullet('Divider lines'),
    ]),
  );
  await store.createNote(
    document: _doc([
      _heading('Book list', 1),
      _numbered('The Left Hand of Darkness'),
      _numbered('Piranesi'),
      _numbered('A Psalm for the Wild-Built'),
    ]),
  );
  await store.createNote(
    document: _doc([
      _heading('Trip to Lisbon', 1),
      _paragraph('Flights on the 14th. Hotel near Alfama.'),
      _quote('Pack light, walk everywhere.'),
    ]),
  );
}

Map<String, Object?> _doc(List<Map<String, Object?>> children) => {
  'document': {'type': 'page', 'children': children},
};

Map<String, Object?> _block(String type, String text, [Map<String, Object?> extra = const {}]) => {
  'type': type,
  'data': {
    ...extra,
    'delta': [
      if (text.isNotEmpty) {'insert': text},
    ],
  },
};

Map<String, Object?> _heading(String text, int level) => _block('heading', text, {'level': level});
Map<String, Object?> _paragraph(String text) => _block('paragraph', text);
Map<String, Object?> _bullet(String text) => _block('bulleted_list', text);
Map<String, Object?> _numbered(String text) => _block('numbered_list', text);
Map<String, Object?> _quote(String text) => _block('quote', text);
Map<String, Object?> _todo(String text, {bool checked = false}) =>
    _block('todo_list', text, {'checked': checked});
Map<String, Object?> _divider() => {'type': 'divider', 'data': <String, Object?>{}};
