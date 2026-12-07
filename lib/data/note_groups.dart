import 'package:intl/intl.dart';

import 'models.dart';

/// A titled run of notes in a list, such as "Pinned" or "Previous 7 Days".
class NoteGroup {
  const NoteGroup(this.title, this.notes);

  final String title;
  final List<Note> notes;
}

List<Note> sortNotes(
  Iterable<Note> notes,
  NoteSort sort, {
  SortDirection order = SortDirection.natural,
}) {
  final list = notes.toList();
  switch (sort) {
    case NoteSort.dateEdited:
      list.sort((a, b) => b.editedAt.compareTo(a.editedAt));
    case NoteSort.dateCreated:
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    case NoteSort.title:
      list.sort((a, b) => _titleOf(a).toLowerCase().compareTo(_titleOf(b).toLowerCase()));
  }
  return order == SortDirection.reversed ? list.reversed.toList() : list;
}

/// Groups notes the way Notes does: Pinned first, then by date when sorted by
/// date. Sorting by title gives one "Notes" group.
List<NoteGroup> groupNotes(
  Iterable<Note> notes, {
  required NoteSort sort,
  SortDirection order = SortDirection.natural,
  required DateTime now,
  bool pinnedFirst = true,
}) {
  final sorted = sortNotes(notes, sort, order: order);
  final pinned = pinnedFirst ? sorted.where((n) => n.pinned).toList() : <Note>[];
  final rest = pinnedFirst ? sorted.where((n) => !n.pinned).toList() : sorted;
  final groups = <NoteGroup>[if (pinned.isNotEmpty) NoteGroup('Pinned', pinned)];
  if (sort == NoteSort.title) {
    if (rest.isNotEmpty) groups.add(NoteGroup('Notes', rest));
    return groups;
  }
  final byTitle = <String, List<Note>>{};
  for (final note in rest) {
    final at = sort == NoteSort.dateCreated ? note.createdAt : note.editedAt;
    byTitle.putIfAbsent(dateGroupTitle(at, now), () => []).add(note);
  }
  groups.addAll(byTitle.entries.map((e) => NoteGroup(e.key, e.value)));
  return groups;
}

String dateGroupTitle(int millis, DateTime now) {
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  final days = _dayDiff(date, now);
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return 'Previous 7 Days';
  if (days < 30) return 'Previous 30 Days';
  if (date.year == now.year) return DateFormat.MMMM().format(date);
  return '${date.year}';
}

/// The short date in a note row: time today, "Yesterday", weekday this week,
/// otherwise the date.
String rowDate(int millis, DateTime now) {
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  final days = _dayDiff(date, now);
  if (days <= 0) return DateFormat.Hm().format(date);
  if (days == 1) return 'Yesterday';
  if (days < 7) return DateFormat.EEEE().format(date);
  return DateFormat.yMd().format(date);
}

/// The date line above a note, for example "8 June 2026 at 18:51".
String editorDate(int millis) {
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  return "${DateFormat('d MMMM y').format(date)} at ${DateFormat.Hm().format(date)}";
}

String noteCountLabel(int count) => count == 1 ? '1 Note' : '$count Notes';

String _titleOf(Note note) => note.title.isEmpty ? 'New Note' : note.title;

int _dayDiff(DateTime date, DateTime now) {
  final a = DateTime(date.year, date.month, date.day);
  final b = DateTime(now.year, now.month, now.day);
  return b.difference(a).inDays;
}
