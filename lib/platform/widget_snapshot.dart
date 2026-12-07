import 'dart:convert';

import '../data/models.dart';

String widgetSnapshot({
  required Iterable<Note> notes,
  required Iterable<Folder> folders,
  required Set<String> noteIds,
  required Set<String> folderIds,
  bool appLocked = false,
}) {
  final selected = <String, Object?>{};
  final byFolder = <String, List<Note>>{};
  final groups = <String, Object?>{};
  if (!appLocked) {
    for (final note in notes.where((n) => n.visible)) {
      if (noteIds.contains(note.id)) selected[note.id] = _summary(note, preview: true);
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
    for (final folder in folders.where((f) => !f.removed && folderIds.contains(f.id))) {
      groups[folder.id] = {
        'title': folder.name,
        'notes': [for (final note in byFolder[folder.id] ?? <Note>[]) _summary(note)],
      };
    }
  }
  return jsonEncode({if (appLocked) 'appLocked': true, 'notes': selected, 'folders': groups});
}

Map<String, Object?> _summary(Note note, {bool preview = false}) => {
  'id': note.id,
  'title': note.title.isEmpty ? 'New Note' : note.title,
  if (note.locked) 'locked': true,
  if (preview && !note.locked) 'preview': note.preview,
};
