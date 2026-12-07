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
      final titles = {for (final note in list) note.id: _titleOf(note).toLowerCase()};
      list.sort((a, b) => titles[a.id]!.compareTo(titles[b.id]!));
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
  final pinned = <Note>[];
  final byTitle = <String, List<Note>>{};
  final dayTitles = <DateTime, String>{};
  for (final note in sorted) {
    if (pinnedFirst && note.pinned) {
      pinned.add(note);
      continue;
    }
    final title = switch (sort) {
      NoteSort.title => 'Notes',
      NoteSort.dateCreated => _dayTitle(note.createdAt, now, dayTitles),
      NoteSort.dateEdited => _dayTitle(note.editedAt, now, dayTitles),
    };
    byTitle.putIfAbsent(title, () => []).add(note);
  }
  return [
    if (pinned.isNotEmpty) NoteGroup('Pinned', pinned),
    for (final entry in byTitle.entries) NoteGroup(entry.key, entry.value),
  ];
}

String _dayTitle(int millis, DateTime now, Map<DateTime, String> titles) {
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  final day = DateTime(date.year, date.month, date.day);
  return titles.putIfAbsent(day, () => _dateGroupTitle(day, now));
}

String dateGroupTitle(int millis, DateTime now) =>
    _dateGroupTitle(DateTime.fromMillisecondsSinceEpoch(millis), now);

String _dateGroupTitle(DateTime date, DateTime now) {
  final days = _dayDiff(date, now);
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return 'Previous 7 Days';
  if (days < 30) return 'Previous 30 Days';
  if (date.year == now.year) return _dateFormat('MMMM').format(date);
  return '${date.year}';
}

/// The short date in a note row: time today, "Yesterday", weekday this week,
/// otherwise the date.
String rowDate(int millis, DateTime now) {
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  final days = _dayDiff(date, now);
  if (days <= 0) return _dateFormat('Hm').format(date);
  if (days == 1) return 'Yesterday';
  if (days < 7) return _dateFormat('EEEE').format(date);
  return _dateFormat('yMd').format(date);
}

final _listDateFormats = <(String, String), DateFormat>{};

DateFormat _dateFormat(String skeleton) {
  final locale = Intl.getCurrentLocale();
  return _listDateFormats.putIfAbsent((skeleton, locale), () => DateFormat(skeleton, locale));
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
