import 'dart:convert';

import 'models.dart';
import 'store.dart';

const backupExtension = 'raynotes';
const _format = 'raynotes-backup';
const _version = 1;

/// The file name of a backup made on [day]: `Raynotes Backup 2026-12-07.raynotes`.
String backupFileName(DateTime day) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Raynotes Backup ${day.year}-${two(day.month)}-${two(day.day)}.$backupExtension';
}

/// A backup as JSON text. Photos live inside note documents as base64, so they
/// travel with their notes. A locked note stays sealed: only its envelope is stored.
Future<String> createBackup(NotesStore store, {required DateTime now}) async {
  final backup = {
    'format': _format,
    'version': _version,
    'exportedAt': now.toUtc().toIso8601String(),
    'folders': [for (final f in await store.allFolders()) f.toJson()],
    'notes': [for (final n in await store.allNotes()) n.toJson()],
    // App Lock belongs to a device: its biometrics may not exist on another.
    'settings': {
      for (final e in (await store.metaEntries('pref.')).entries)
        if (!e.key.startsWith('pref.appLock')) e.key: e.value,
    },
  };
  return jsonEncode(backup);
}

/// Reads a backup and merges it into [store]: by id, the newer version wins.
/// Returns how many records changed. Throws a [FormatException] when [text] is not a Raynotes backup.
Future<int> restoreBackup(NotesStore store, String text) async {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw const FormatException('This is not a Raynotes backup.');
  }
  if (json is! Map || json['format'] != _format) {
    throw const FormatException('This is not a Raynotes backup.');
  }
  if ((json['version'] as int? ?? 0) > _version) {
    throw const FormatException('This backup comes from a newer version of Raynotes.');
  }
  final List<Folder> folders;
  final List<Note> notes;
  try {
    folders = [
      for (final f in json['folders'] as List) Folder.fromJson((f as Map).cast<String, Object?>()),
    ];
    notes = [
      for (final n in json['notes'] as List) Note.fromJson((n as Map).cast<String, Object?>()),
    ];
  } on Object {
    throw const FormatException('This backup is damaged.');
  }
  final settings = (json['settings'] as Map?)?.cast<String, Object?>() ?? const {};
  return store.mergeBackup(folders: folders, notes: notes, settings: settings);
}

/// Counts and sizes for the Storage page.
class StorageUsage {
  const StorageUsage({
    required this.notes,
    required this.noteBytes,
    required this.photos,
    required this.photoBytes,
    required this.folders,
    required this.deleted,
    this.noteSizes = const [],
  });

  final int notes;
  final int noteBytes;
  final int photos;
  final int photoBytes;
  final int folders;
  final int deleted;
  final List<({String title, int bytes})> noteSizes;
}

Future<StorageUsage> measureStorage(NotesStore store) async {
  var notes = 0, noteBytes = 0, photos = 0, photoBytes = 0, deleted = 0;
  final sizes = <({String title, int bytes})>[];
  for (final note in await store.allNotes()) {
    if (note.inTrash) deleted++;
    if (note.visible) notes++;
    var size = utf8.encode(jsonEncode(note.toJson())).length;
    var mediaBytes = 0;
    for (final photo in _photos(note.document['document'])) {
      photos++;
      mediaBytes += photo.length * 3 ~/ 4;
      size -= photo.length;
    }
    photoBytes += mediaBytes;
    noteBytes += size;
    if (!note.purged) sizes.add((title: note.title, bytes: size + mediaBytes));
  }
  final folders = await store.allFolders();
  deleted += folders.where((f) => f.inTrash).length;
  return StorageUsage(
    notes: notes,
    noteBytes: noteBytes,
    photos: photos,
    photoBytes: photoBytes,
    folders: folders.where((f) => f.visible).length,
    deleted: deleted,
    noteSizes: sizes..sort((a, b) => b.bytes.compareTo(a.bytes)),
  );
}

Iterable<String> _photos(Object? node) sync* {
  if (node is! Map) return;
  final data = node['data'];
  if (node['type'] == 'image' && data is Map && data['url'] is String) {
    yield data['url'] as String;
  }
  final children = node['children'];
  if (children is List) {
    for (final child in children) {
      yield* _photos(child);
    }
  }
}
