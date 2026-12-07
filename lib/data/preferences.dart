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

/// Which Liquid Glass look the app chrome uses.
enum GlassStylePref {
  glass('Glass'),
  classic('Classic');

  const GlassStylePref(this.label);

  final String label;
}

const _sortKey = 'pref.sort';
const _newNoteKey = 'pref.newNoteStyle';
const _glassStyleKey = 'pref.glassStyle';
const _reduceTransparencyKey = 'pref.reduceTransparency';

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

  Future<GlassStylePref> glassStyle() async =>
      _glassStyleFrom(await readMeta<String>(_glassStyleKey));

  Stream<GlassStylePref> watchGlassStyle() =>
      watchMeta<String>(_glassStyleKey).map(_glassStyleFrom);

  Future<void> setGlassStyle(GlassStylePref style) => writeMeta(_glassStyleKey, style.name);

  Future<bool> reduceTransparency() async => await readMeta<bool>(_reduceTransparencyKey) ?? false;

  Stream<bool> watchReduceTransparency() =>
      watchMeta<bool>(_reduceTransparencyKey).map((value) => value ?? false);

  Future<void> setReduceTransparency(bool value) => writeMeta(_reduceTransparencyKey, value);
}

GlassStylePref _glassStyleFrom(String? name) =>
    GlassStylePref.values.asNameMap()[name] ?? GlassStylePref.glass;

NoteSort _sortFrom(String? name) => NoteSort.values.asNameMap()[name] ?? NoteSort.dateEdited;
