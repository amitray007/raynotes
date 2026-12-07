import 'models.dart';
import 'store.dart';

/// The text style a new note starts with ("New Notes Start With" in Notes).
enum NewNoteStyle {
  title('Title', 1),
  heading('Heading', 2),
  subheading('Subheading', 3),
  body('Body', null);

  const NewNoteStyle(this.label, this.headingLevel);

  final String label;
  final int? headingLevel;
}

const _sortKey = 'pref.sort';
const _newNoteKey = 'pref.newNoteStyle';

extension Preferences on NotesStore {
  Stream<NoteSort> watchSort() => watchMeta<String>(_sortKey).map(_sortFrom);

  Future<NoteSort> sort() async => _sortFrom(await readMeta<String>(_sortKey));

  Future<void> setSort(NoteSort sort) => writeMeta(_sortKey, sort.name);

  Future<NewNoteStyle> newNoteStyle() async {
    final name = await readMeta<String>(_newNoteKey);
    return NewNoteStyle.values.asNameMap()[name] ?? NewNoteStyle.title;
  }

  Stream<NewNoteStyle> watchNewNoteStyle() =>
      watchMeta<String>(_newNoteKey)
          .map((name) => NewNoteStyle.values.asNameMap()[name] ?? NewNoteStyle.title);

  Future<void> setNewNoteStyle(NewNoteStyle style) => writeMeta(_newNoteKey, style.name);
}

NoteSort _sortFrom(String? name) => NoteSort.values.asNameMap()[name] ?? NoteSort.dateEdited;
