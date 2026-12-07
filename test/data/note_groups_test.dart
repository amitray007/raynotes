import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_groups.dart';

final now = DateTime(2026, 12, 7, 15, 0);

Note note(String title, DateTime edited, {bool pinned = false}) => Note(
  id: title,
  folderId: 'notes',
  document: const {},
  title: title,
  preview: '',
  plainText: title,
  tags: const [],
  createdAt: edited.millisecondsSinceEpoch,
  updatedAt: edited.millisecondsSinceEpoch,
  editedAt: edited.millisecondsSinceEpoch,
  pinned: pinned,
);

void main() {
  test('groups by Pinned, then date buckets, newest first', () {
    final groups = groupNotes(
      [
        note('old', DateTime(2025, 3, 1)),
        note('today', DateTime(2026, 12, 7, 9)),
        note('pinned', DateTime(2026, 1, 1), pinned: true),
        note('yesterday', DateTime(2026, 12, 6, 23)),
        note('week', DateTime(2026, 12, 3)),
        note('month', DateTime(2026, 11, 20)),
        note('october', DateTime(2026, 10, 2)),
      ],
      sort: NoteSort.dateEdited,
      now: now,
    );
    expect(groups.map((g) => g.title), [
      'Pinned',
      'Today',
      'Yesterday',
      'Previous 7 Days',
      'Previous 30 Days',
      'October',
      '2025',
    ]);
    expect(groups.first.notes.single.title, 'pinned');
  });

  test('sorting by title gives one alphabetical group', () {
    final groups = groupNotes(
      [note('beta', DateTime(2026, 12, 7)), note('Alpha', DateTime(2026, 1, 1))],
      sort: NoteSort.title,
      now: now,
    );
    expect(groups.single.title, 'Notes');
    expect(groups.single.notes.map((n) => n.title), ['Alpha', 'beta']);
  });

  test('row dates follow Notes', () {
    expect(rowDate(DateTime(2026, 12, 7, 9, 5).millisecondsSinceEpoch, now), '09:05');
    expect(rowDate(DateTime(2026, 12, 6).millisecondsSinceEpoch, now), 'Yesterday');
    expect(rowDate(DateTime(2026, 12, 3).millisecondsSinceEpoch, now), 'Thursday');
  });

  test('note counts use the singular for one', () {
    expect(noteCountLabel(1), '1 Note');
    expect(noteCountLabel(3), '3 Notes');
  });

  test('a reversed order flips dates and titles', () {
    final notes = [
      note('b', DateTime(2026, 12, 7, 9)),
      note('a', DateTime(2026, 12, 6)),
      note('c', DateTime(2026, 12, 7, 12)),
    ];
    List<String> titles(NoteSort sort, SortDirection order) =>
        sortNotes(notes, sort, order: order).map((n) => n.title).toList();

    expect(titles(NoteSort.dateEdited, SortDirection.natural), ['c', 'b', 'a']);
    expect(titles(NoteSort.dateEdited, SortDirection.reversed), ['a', 'b', 'c']);
    expect(titles(NoteSort.title, SortDirection.natural), ['a', 'b', 'c']);
    expect(titles(NoteSort.title, SortDirection.reversed), ['c', 'b', 'a']);
    expect(SortDirection.natural.label(NoteSort.title), 'A to Z');
    expect(SortDirection.reversed.label(NoteSort.dateCreated), 'Oldest First');
  });
}
