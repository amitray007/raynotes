import 'package:intl/intl.dart';

import '../l10n/strings.dart';
import 'models.dart';

/// A titled run of notes in a list, such as "Pinned" or "Previous 7 Days".
class NoteGroup<T extends NoteListItem> {
  const NoteGroup(this.title, this.notes);

  final String title;
  final List<T> notes;
}

List<T> sortNotes<T extends NoteListItem>(
  Iterable<T> notes,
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
List<NoteGroup<T>> groupNotes<T extends NoteListItem>(
  Iterable<T> notes, {
  required NoteSort sort,
  SortDirection order = SortDirection.natural,
  required DateTime now,
  bool pinnedFirst = true,
  AppLocalizations? strings,
}) {
  final l10n = strings ?? englishStrings;
  final sorted = sortNotes(notes, sort, order: order);
  final pinned = <T>[];
  final byTitle = <String, List<T>>{};
  var dayStart = 0;
  var dayEnd = 0;
  var dayTitle = '';
  for (final note in sorted) {
    if (pinnedFirst && note.pinned) {
      pinned.add(note);
      continue;
    }
    if (sort == NoteSort.title) {
      byTitle.putIfAbsent(l10n.notes, () => []).add(note);
      continue;
    }
    final millis = sort == NoteSort.dateCreated ? note.createdAt : note.editedAt;
    if (millis < dayStart || millis >= dayEnd) {
      final date = DateTime.fromMillisecondsSinceEpoch(millis);
      final day = DateTime(date.year, date.month, date.day);
      dayStart = day.millisecondsSinceEpoch;
      dayEnd = DateTime(date.year, date.month, date.day + 1).millisecondsSinceEpoch;
      dayTitle = _dateGroupTitle(day, now, l10n);
    }
    byTitle.putIfAbsent(dayTitle, () => []).add(note);
  }
  return [
    if (pinned.isNotEmpty) NoteGroup(l10n.pinned, pinned),
    for (final entry in byTitle.entries) NoteGroup(entry.key, entry.value),
  ];
}

String dateGroupTitle(int millis, DateTime now) =>
    _dateGroupTitle(DateTime.fromMillisecondsSinceEpoch(millis), now, englishStrings);

String _dateGroupTitle(DateTime date, DateTime now, AppLocalizations l10n) {
  final days = _dayDiff(date, now);
  if (days <= 0) return l10n.today;
  if (days == 1) return l10n.yesterday;
  if (days < 7) return l10n.previousSevenDays;
  if (days < 30) return l10n.previousThirtyDays;
  if (date.year == now.year) return _dateFormat('MMMM', l10n.dateLocale).format(date);
  return _dateFormat('y', l10n.dateLocale).format(date);
}

/// The short date in a note row: time today, "Yesterday", weekday this week,
/// otherwise the date.
String rowDate(int millis, DateTime now, {AppLocalizations? strings}) {
  final l10n = strings ?? englishStrings;
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  final days = _dayDiff(date, now);
  if (days <= 0) return _dateFormat('Hm', l10n.dateLocale).format(date);
  if (days == 1) return l10n.yesterday;
  if (days < 7) return _dateFormat('EEEE', l10n.dateLocale).format(date);
  return _dateFormat('yMd', l10n.dateLocale).format(date);
}

final _listDateFormats = <(String, String), DateFormat>{};

DateFormat _dateFormat(String skeleton, String locale) {
  return _listDateFormats.putIfAbsent((skeleton, locale), () => DateFormat(skeleton, locale));
}

/// The date line above a note, for example "8 June 2026 at 18:51".
String editorDate(int millis) {
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  return "${DateFormat('d MMMM y').format(date)} at ${DateFormat.Hm().format(date)}";
}

String noteCountLabel(int count) => englishStrings.noteCount(count);

String _titleOf(NoteListItem note) => note.title.isEmpty ? 'New Note' : note.title;

int _dayDiff(DateTime date, DateTime now) {
  final a = DateTime(date.year, date.month, date.day);
  final b = DateTime(now.year, now.month, now.day);
  return b.difference(a).inDays;
}
