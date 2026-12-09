import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;

import 'blobs/binary_ref.dart';
import 'blobs/binary_resolver.dart';
import 'models.dart';
import 'note_content.dart';
import 'note_lock.dart';
import 'store.dart';

const backupExtension = 'raynotes';
const _format = 'raynotes-backup';
const _version = 3;

/// The file name of a backup made on [day]: `Raynotes Backup 2026-12-07.raynotes`.
String backupFileName(DateTime day) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Raynotes Backup ${day.year}-${two(day.month)}-${two(day.day)}.$backupExtension';
}

/// A backup as JSON text. Photos live inside note documents as base64, so they
/// travel with their notes. A locked note stays sealed: only its envelope is stored.
Future<String> createBackup(
  NotesStore store, {
  required DateTime now,
  void Function(int)? onOmittedDrafts,
}) async {
  final stored = await store.backupRows();
  if (stored.notes.any((row) => isLocalSyncCopy(row['id'] as String) && row['lock'] == null)) {
    throw const FormatException('Lock local sync copies before backing up.');
  }
  final input = _backupInput(stored, now);
  final text = await compute((input) => jsonEncode(_backupPayload(input)), input);
  onOmittedDrafts?.call(input.omittedDrafts);
  return text;
}

typedef _BackupInput = ({DateTime now, BackupRows rows, int omittedDrafts});

_BackupInput _backupInput(BackupRows rows, DateTime now) {
  final portable = {
    for (final entry in rows.recoveries.entries)
      if ((entry.value['lock'] as Map?)?[deviceDraftLockKey] != true) entry.key: entry.value,
  };
  return (
    now: now,
    rows: (
      folders: rows.folders,
      notes: rows.notes,
      recoveries: portable,
      settings: rows.settings,
      passwordCheck: rows.passwordCheck,
    ),
    omittedDrafts: rows.recoveries.length - portable.length,
  );
}

Future<({int notes, int bytes})> backupSize(NotesStore store) async => compute((input) {
  final counter = _ByteCount();
  JsonUtf8Encoder().startChunkedConversion(counter)
    ..add(_backupPayload(input))
    ..close();
  return (notes: input.rows.notes.length + input.rows.recoveries.length, bytes: counter.bytes);
}, _backupInput(await store.backupRows(), DateTime.now()));

class _ByteCount implements Sink<List<int>> {
  int bytes = 0;

  @override
  void add(List<int> chunk) => bytes += chunk.length;

  @override
  void close() {}
}

Map<String, Object?> _backupPayload(_BackupInput input) => {
  'format': _format,
  'version': _version,
  'exportedAt': input.now.toUtc().toIso8601String(),
  'folders': [for (final folder in input.rows.folders) Folder.fromJson(folder).toJson()],
  'notes': [for (final note in input.rows.notes) _backupNote(note)],
  'recoveries': [
    for (final entry in input.rows.recoveries.entries)
      {..._backupNote(entry.value), 'recoveryId': entry.key},
  ],
  if (input.omittedDrafts > 0) 'omittedDrafts': input.omittedDrafts,
  if (input.rows.recoveries.isNotEmpty || input.rows.notes.any((note) => note['lock'] != null))
    'passwordCheck': ?input.rows.passwordCheck,
  // App Lock belongs to a device: its biometrics may not exist on another.
  'settings': {
    for (final entry in input.rows.settings.entries)
      if (!entry.key.startsWith('pref.appLock')) entry.key: entry.value,
  },
};

Map<String, Object?> _backupNote(Map<String, Object?> json) {
  final note = Note.fromJson(json);
  return (note.locked
          ? note.copyWith(document: const {}, title: '', preview: '', plainText: '', tags: const [])
          : note)
      .toJson();
}

/// Reads a backup and merges it into [store]: by id, the newer version wins.
/// Returns how many records changed. Throws a [FormatException] when [text] is not a Raynotes backup.
Future<int> restoreBackup(
  NotesStore store,
  String text, {
  bool asNew = false,
  NoteLocker? locker,
  Future<bool> Function()? requestCurrentPassword,
  Future<String?> Function(Note note)? requestBackupPassword,
}) async {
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
  final List<({String? key, Note note})> recoveries;
  final Map<String, Object?>? passwordCheck;
  try {
    folders = [
      for (final f in json['folders'] as List) Folder.fromJson((f as Map).cast<String, Object?>()),
    ];
    notes = [
      for (final n in json['notes'] as List) Note.fromJson((n as Map).cast<String, Object?>()),
    ];
    recoveries = [
      for (final n in (json['recoveries'] as List?) ?? const [])
        (key: (n as Map)['recoveryId'] as String?, note: Note.fromJson(n.cast<String, Object?>())),
    ];
    passwordCheck = (json['passwordCheck'] as Map?)?.cast<String, Object?>();
  } on Object {
    throw const FormatException('This backup is damaged.');
  }
  final settings = (json['settings'] as Map?)?.cast<String, Object?>() ?? const {};
  final candidates = await store.backupCandidates(notes, asNew: asNew);
  final pendingRecoveries = await store.backupRecoveryCandidates(recoveries, asNew: asNew);
  if (!candidates.any((note) => note.locked) && pendingRecoveries.isEmpty) {
    return store.mergeBackup(folders: folders, notes: candidates, settings: settings, asNew: asNew);
  }
  if (locker == null) {
    throw const FormatException('Unlock Notes to restore a backup containing locked notes.');
  }
  final verified = await locker.prepareBackupLocks(
    store,
    candidates,
    recoveries: pendingRecoveries,
    backupCheck: passwordCheck,
    requestCurrentPassword: requestCurrentPassword,
    requestBackupPassword: requestBackupPassword,
  );
  return store.mergeBackup(
    folders: folders,
    notes: verified.notes,
    recoveries: verified.recoveries,
    settings: settings,
    asNew: asNew,
    verifiedPassword: verified.password,
  );
}

typedef NoteStorage = ({String id, String title, int bytes, int editedAt, bool inTrash});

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
  final List<NoteStorage> noteSizes;
}

Future<StorageUsage> measureStorage(
  NotesStore store, {
  BinaryResolver binaries = const BinaryResolver(),
}) async {
  final blobs = await binaries.store;
  final blobSizes = <String, int>{};
  final photoBlobIds = <String>{};
  var notes = 0, noteBytes = 0, photos = 0, photoBytes = 0, deleted = 0;
  final sizes = <NoteStorage>[];
  for (final note in await store.allNotes()) {
    if (note.inTrash) deleted++;
    if (note.visible) notes++;
    var size = utf8.encode(jsonEncode(note.toJson())).length;
    var mediaBytes = 0;
    final blobIds = <String>{};

    bool recordBlob(String value, {required bool photo}) {
      final id = BinaryRef.idOf(value);
      if (id == null) return false;
      blobIds.add(id);
      if (photo) photoBlobIds.add(id);
      return true;
    }

    final root = note.document['document'];
    final cover = readPageCover(note.document);
    for (final photo in [?cover, ...notePhotos(root)]) {
      photos++;
      if (!recordBlob(photo, photo: true)) {
        mediaBytes += photo.length * 3 ~/ 4;
        size -= photo.length;
      }
    }
    final background = readPagePhoto(note.document);
    for (final photo in [background?['source'], background?['blurred']].whereType<String>()) {
      recordBlob(photo, photo: true);
    }
    for (final attachment in noteAttachmentValues(root)) {
      recordBlob(attachment, photo: false);
    }

    photoBytes += mediaBytes;
    noteBytes += size;
    var referencedBytes = 0;
    for (final id in blobIds) {
      final bytes = blobSizes[id] ??= (await blobs?.get('${BinaryRef.prefix}$id'))?.length ?? 0;
      referencedBytes += bytes;
    }
    sizes.add((
      id: note.id,
      title: note.title,
      bytes: size + mediaBytes + referencedBytes,
      editedAt: note.editedAt,
      inTrash: note.inTrash,
    ));
  }
  if (blobs != null) {
    // Count stored blobs even when none of the notes shown here reference them.
    for (final ref in await blobs.list()) {
      final id = BinaryRef.idOf(ref)!;
      blobSizes[id] ??= (await blobs.get(ref))?.length ?? 0;
    }
  }
  for (final entry in blobSizes.entries) {
    if (photoBlobIds.contains(entry.key)) {
      photoBytes += entry.value;
    } else {
      noteBytes += entry.value;
    }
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
