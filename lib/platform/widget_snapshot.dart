import 'dart:convert';

import '../data/models.dart';
import '../l10n/strings.dart';

String widgetSnapshot({
  required Iterable<Note> notes,
  required Iterable<Folder> folders,
  required Set<String> noteIds,
  required Set<String> folderIds,
  bool appLocked = false,
  AppLocalizations? strings,
}) {
  final l10n = strings ?? englishStrings;
  final selected = <String, Object?>{};
  final byFolder = <String, List<Note>>{};
  final groups = <String, Object?>{};
  if (!appLocked) {
    for (final note in notes.where((n) => n.visible)) {
      if (noteIds.contains(note.id)) selected[note.id] = _summary(note, l10n, preview: true);
      if (folderIds.contains(note.folderId)) {
        final latest = byFolder.putIfAbsent(note.folderId, () => []);
        latest.add(note);
        latest.sort((a, b) {
          final order = b.editedAt.compareTo(a.editedAt);
          return order == 0 ? a.id.compareTo(b.id) : order;
        });
        if (latest.length > 3) latest.removeLast();
      }
    }
    for (final folder in folders.where((f) => f.visible && folderIds.contains(f.id))) {
      groups[folder.id] = {
        'title': folder.localizedName(l10n),
        'notes': [for (final note in byFolder[folder.id] ?? <Note>[]) _summary(note, l10n)],
      };
    }
  }
  return jsonEncode({if (appLocked) 'appLocked': true, 'notes': selected, 'folders': groups});
}

Map<String, Object?> _summary(Note note, AppLocalizations l10n, {bool preview = false}) => {
  'id': note.id,
  'title': note.title.isEmpty ? l10n.newNote : note.title,
  if (note.locked) 'locked': true,
  if (preview && !note.locked) 'preview': note.preview,
};
