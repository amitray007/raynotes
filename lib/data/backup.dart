import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:json_events/json_events.dart';
import 'package:path_provider/path_provider.dart';

import 'blobs/binary_ref.dart';
import 'blobs/binary_resolver.dart';
import 'blobs/blob_store.dart';
import 'blobs/document_binaries.dart';
import 'models.dart';
import 'note_content.dart';
import 'note_lock.dart';
import 'store.dart';

part 'backup_archive.dart';

const backupExtension = 'raynotes';
const _format = 'raynotes-backup';
const _version = 4;

/// The file name of a backup made on [day]: `Raynotes Backup 2026-12-07.raynotes`.
String backupFileName(DateTime day) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Raynotes Backup ${day.year}-${two(day.month)}-${two(day.day)}.$backupExtension';
}

/// A self-contained JSON backup. Locked media travels inside the sealed envelopes.
Future<String> createBackup(
  NotesStore store, {
  required DateTime now,
  void Function(int)? onOmittedDrafts,
  void Function(int)? onMissingMedia,
}) => utf8.decoder
    .bind(
      backupBytes(
        store,
        now: now,
        onOmittedDrafts: onOmittedDrafts,
        onMissingMedia: onMissingMedia,
      ),
    )
    .join();

/// Streams one v4 JSON archive with backpressure from the destination.
///
/// Media that this device does not hold is left out and listed in the archive,
/// so that one lost photo does not stop every backup.
Stream<Uint8List> backupBytes(
  NotesStore store, {
  required DateTime now,
  void Function(int)? onOmittedDrafts,
  void Function(int)? onMissingMedia,
}) async* {
  final input = await _backupInput(store);
  if (input.rows.notes.any((row) => isLocalSyncCopy(row['id'] as String) && row['lock'] == null)) {
    throw const FormatException('Lock local sync copies before backing up.');
  }
  final buffer = BytesBuilder(copy: false);
  final media = _BackupMedia(store.binaries);
  await for (final part in _archiveParts(input, now, media)) {
    buffer.add(part);
    if (buffer.length >= _archiveChunkSize) yield buffer.takeBytes();
  }
  if (buffer.isNotEmpty) yield buffer.takeBytes();
  onOmittedDrafts?.call(input.omittedDrafts);
  onMissingMedia?.call(media.missing.length);
}

const _archiveChunkSize = 256 * 1024;
const _binaryChunkSize = 3 * 64 * 1024; // Only the last base64 chunk may need padding.
final _jsonBytes = JsonUtf8Encoder();

typedef _BackupInput = ({BackupRows rows, int omittedDrafts, Set<String> blobIds});

Future<_BackupInput> _backupInput(NotesStore store) async {
  final rows = await store.backupRows();
  final portable = {
    for (final entry in rows.recoveries.entries)
      if ((entry.value['lock'] as Map?)?[deviceDraftLockKey] != true) entry.key: entry.value,
  };
  final ids = <String>{};
  for (final row in [...rows.notes, ...portable.values]) {
    if (row['document'] case final Map document when row['lock'] == null) {
      ids.addAll(noteBlobIds(document.cast<String, Object?>()));
    }
  }
  return (
    blobIds: ids,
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

/// Reads the media for one backup and notes what is [missing].
class _BackupMedia {
  _BackupMedia(this._binaries);

  final BinaryResolver _binaries;
  final missing = <String>{};
  final _waited = Stopwatch();

  /// Every photo looks missing without a store, and that is not a backup.
  Future<void> requireStore(Set<String> ids) async {
    if (ids.isNotEmpty && await _binaries.store == null) {
      throw const FormatException('Note media is unavailable');
    }
  }

  /// The media, or null when it is lost, unreadable or no longer matches its
  /// [id]. A restore rejects a whole archive for one such file.
  Future<Uint8List?> read(String id) => _find(id, (binaries, ref) async {
    final bytes = await binaries.loadBinary(ref);
    return bytes != null && await hashBlob(bytes) == id ? bytes : null;
  });

  Future<int?> length(String id) => _find(id, (binaries, ref) => binaries.binaryLength(ref));

  Future<T?> _find<T>(String id, Future<T?> Function(BinaryResolver, String) load) async {
    final ref = '${BinaryRef.prefix}$id';
    T? found;
    try {
      found = await load(BinaryResolver(store: _binaries.store), ref);
      // A server that does not answer must not cost its time limit per photo.
      if (found == null && _waited.elapsed < _downloadPatience) {
        _waited.start();
        found = await load(_binaries, ref);
        _waited.stop();
        if (found != null) _waited.reset();
      }
    } on IOException {
      _waited.stop();
    }
    if (found == null) missing.add(id);
    return found;
  }
}

/// How long a backup waits for downloads that bring nothing.
const _downloadPatience = Duration(seconds: 30);

Stream<List<int>> _base64Chunks(Uint8List bytes) async* {
  for (var start = 0; start < bytes.length; start += _binaryChunkSize) {
    final end = (start + _binaryChunkSize).clamp(0, bytes.length);
    yield ascii.encode(base64Encode(Uint8List.sublistView(bytes, start, end)));
  }
}

Future<({int notes, int bytes})> backupSize(NotesStore store) async {
  final input = await _backupInput(store);
  final rows = input.rows;
  final media = _BackupMedia(store.binaries);
  final mediaBytes = await _backupMediaSize(media, input.blobIds);
  final jsonBytes = await _backupJsonSize(input, media.missing);
  return (
    notes: rows.notes.length + rows.recoveries.length,
    bytes: _archiveHeader(DateTime.now()).length + jsonBytes + mediaBytes,
  );
}

Future<int> _backupMediaSize(_BackupMedia media, Set<String> ids) async {
  await media.requireStore(ids);
  var count = 0;
  for (final id in ids) {
    final length = await media.length(id);
    if (length == null) continue;
    if (count > 0) count++;
    count += _blobHeader(id).length + ((length + 2) ~/ 3) * 4 + 1;
  }
  return count;
}

Future<int> _backupJsonSize(_BackupInput input, Set<String> missing) async {
  final rows = input.rows;
  var count = 0;
  count += _foldersStart.length + await _jsonArraySize(rows.folders.map(_backupFolder));
  count += _notesStart.length + await _jsonArraySize(rows.notes.map(_backupNote));
  count +=
      _recoveriesStart.length + await _jsonArraySize(rows.recoveries.entries.map(_backupRecovery));
  // The tail object's opening brace counts the comma before the first field.
  count +=
      1 + _jsonSize(_archiveTail(input, missing)); // Close the recoveries array and count the tail.
  return count;
}

Future<int> _jsonArraySize(Iterable<Map<String, Object?>> rows) async {
  var count = 0;
  final slice = Stopwatch()..start();
  for (final row in rows) {
    if (count > 0) count++;
    count += _jsonSize(row);
    if (slice.elapsedMicroseconds >= 8000) {
      await Future<void>.delayed(Duration.zero);
      slice.reset();
    }
  }
  return count;
}

int _jsonStringSize(String value) {
  var bytes = value.length + 2;
  for (var i = 0; i < value.length; i++) {
    final unit = value.codeUnitAt(i);
    if (unit < 0x20) {
      bytes += switch (unit) {
        0x08 || 0x09 || 0x0a || 0x0c || 0x0d => 1,
        _ => 5,
      };
    } else if (unit == 0x22 || unit == 0x5c) {
      bytes++;
    } else if (unit >= 0x80) {
      if (unit < 0x800) {
        bytes++;
      } else if (unit < 0xd800 || unit > 0xdfff) {
        bytes += 2;
      } else if (unit <= 0xdbff &&
          i + 1 < value.length &&
          (value.codeUnitAt(i + 1) & 0xfc00) == 0xdc00) {
        bytes += 2;
        i++;
      } else {
        bytes += 5; // A lone surrogate is a six-byte JSON escape.
      }
    }
  }
  return bytes;
}

int _jsonSize(Object? value) {
  switch (value) {
    case String():
      return _jsonStringSize(value);
    case Map():
      var bytes = value.isEmpty ? 2 : value.length + 1;
      value.forEach((key, field) => bytes += _jsonStringSize(key as String) + 1 + _jsonSize(field));
      return bytes;
    case List():
      var bytes = value.isEmpty ? 2 : value.length + 1;
      for (final item in value) {
        bytes += _jsonSize(item);
      }
      return bytes;
    case null || true:
      return 4;
    case false:
      return 5;
    case num() when value.isFinite:
      return value.toString().length;
    default:
      return _jsonBytes.convert(value).length;
  }
}

const _foldersStart = '},"folders":[';
const _notesStart = '],"notes":[';
const _recoveriesStart = '],"recoveries":[';
const _missingBlobsKey = 'missingBlobs';

String _archiveHeader(DateTime now) =>
    '{"format":"$_format","version":$_version,'
    '"exportedAt":${jsonEncode(now.toUtc().toIso8601String())},"blobs":{';

String _blobHeader(String id) => '"$id":"';

Map<String, Object?> _backupFolder(Map<String, Object?> row) => Folder.fromJson(row).toJson();

Map<String, Object?> _backupRecovery(MapEntry<String, Map<String, Object?>> row) => {
  ..._backupNote(row.value),
  'recoveryId': row.key,
};

Map<String, Object?> _archiveTail(_BackupInput input, Set<String> missing) => {
  if (missing.isNotEmpty) _missingBlobsKey: [...missing],
  if (input.omittedDrafts > 0) 'omittedDrafts': input.omittedDrafts,
  if (input.rows.recoveries.isNotEmpty || input.rows.notes.any((note) => note['lock'] != null))
    'passwordCheck': ?input.rows.passwordCheck,
  // App Lock belongs to a device: its biometrics may not exist on another.
  'settings': {
    for (final entry in input.rows.settings.entries)
      if (!entry.key.startsWith('pref.appLock')) entry.key: entry.value,
  },
};

Stream<List<int>> _archiveParts(_BackupInput input, DateTime now, _BackupMedia media) async* {
  await media.requireStore(input.blobIds);
  yield utf8.encode(_archiveHeader(now));
  var first = true;
  for (final id in input.blobIds) {
    final bytes = await media.read(id);
    if (bytes == null) continue;
    if (!first) yield const [0x2c];
    first = false;
    yield utf8.encode(_blobHeader(id));
    yield* _base64Chunks(bytes);
    yield const [0x22];
  }
  yield utf8.encode(_foldersStart);
  yield* _jsonArray(input.rows.folders.map(_backupFolder));
  yield utf8.encode(_notesStart);
  yield* _jsonArray(input.rows.notes.map(_backupNote));
  yield utf8.encode(_recoveriesStart);
  yield* _jsonArray(input.rows.recoveries.entries.map(_backupRecovery));
  yield const [0x5d];
  for (final entry in _archiveTail(input, media.missing).entries) {
    yield utf8.encode(',${jsonEncode(entry.key)}:');
    yield _jsonBytes.convert(entry.value);
  }
  yield const [0x7d];
}

Stream<List<int>> _jsonArray(Iterable<Map<String, Object?>> rows) async* {
  var first = true;
  for (final row in rows) {
    if (!first) yield const [0x2c];
    first = false;
    yield _jsonBytes.convert(row);
  }
}

Map<String, Object?> _backupNote(Map<String, Object?> json) {
  final note = Note.fromStoredJson(json);
  return (note.locked
          ? note.copyWith(document: const {}, title: '', preview: '', plainText: '', tags: const [])
          : note)
      .toJson();
}

/// Reads a backup and merges it into [store]: by id, the newer version wins.
/// Returns how many records changed. Throws a [FormatException] when [text] is not a Raynotes backup.
/// [skipLocked] restores the rest of a backup whose password is lost.
Future<int> restoreBackup(
  NotesStore store,
  String text, {
  bool asNew = false,
  bool skipLocked = false,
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
  return _restoreBackup(
    store,
    json,
    readBlob: (value) async => base64Decode(value as String),
    isBlob: (value) => value is String,
    asNew: asNew,
    skipLocked: skipLocked,
    locker: locker,
    requestCurrentPassword: requestCurrentPassword,
    requestBackupPassword: requestBackupPassword,
  );
}

Future<int> _restoreBackup(
  NotesStore store,
  Object? json, {
  required Future<Uint8List> Function(Object?) readBlob,
  required bool Function(Object?) isBlob,
  required bool asNew,
  required bool skipLocked,
  required NoteLocker? locker,
  required Future<bool> Function()? requestCurrentPassword,
  required Future<String?> Function(Note note)? requestBackupPassword,
}) async {
  if (json is! Map || json['format'] != _format) {
    throw const FormatException('This is not a Raynotes backup.');
  }
  final version = json['version'];
  if (version != null && version is! int) {
    throw const FormatException('This backup is damaged.');
  }
  if (version is int && version > _version) {
    throw const FormatException('This backup comes from a newer version of Raynotes.');
  }
  final List<Folder> folders;
  final List<Note> notes;
  final List<({String? key, Note note})> recoveries;
  final Set<String> missingBlobs;
  final Map<String, Object?>? passwordCheck;
  try {
    folders = [
      for (final f in json['folders'] as List) Folder.fromJson((f as Map).cast<String, Object?>()),
    ];
    notes = [
      for (final n in json['notes'] as List) Note.fromJson((n as Map).cast<String, Object?>()),
    ];
    if (skipLocked) notes.removeWhere((note) => note.locked);
    recoveries = [
      if (!skipLocked)
        for (final n in (json['recoveries'] as List?) ?? const [])
          (
            key: (n as Map)['recoveryId'] as String?,
            note: Note.fromJson(n.cast<String, Object?>()),
          ),
    ];
    missingBlobs = {...?(json[_missingBlobsKey] as List?)?.cast<String>()};
    passwordCheck = (json['passwordCheck'] as Map?)?.cast<String, Object?>();
  } on Object {
    throw const FormatException('This backup is damaged.');
  }
  final settings = (json['settings'] as Map?)?.cast<String, Object?>() ?? const {};
  final media = json['blobs'];
  // Only the password check needs a preflight selection. The merge checks versions in its
  // own transaction.
  final candidates = notes.any((note) => note.locked)
      ? await store.backupCandidates(notes, asNew: asNew)
      : notes;
  final pendingRecoveries = recoveries.isEmpty
      ? const <BackupRecovery>[]
      : await store.backupRecoveryCandidates(recoveries, asNew: asNew);
  Future<void> restoreMedia() => _restoreBlobs(
    store.binaries,
    media,
    version == _version,
    missingBlobs,
    [...notes, ...recoveries.map((row) => row.note)],
    readBlob: readBlob,
    isBlob: isBlob,
  );
  if (!candidates.any((note) => note.locked) && pendingRecoveries.isEmpty) {
    await restoreMedia();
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
  await restoreMedia();
  return store.mergeBackup(
    folders: folders,
    notes: verified.notes,
    recoveries: verified.recoveries,
    settings: settings,
    asNew: asNew,
    verifiedPassword: verified.password,
  );
}

Future<void> _restoreBlobs(
  BinaryResolver binaries,
  Object? media,
  bool includesBlobs,
  Set<String> missing,
  Iterable<Note> notes, {
  required Future<Uint8List> Function(Object?) readBlob,
  required bool Function(Object?) isBlob,
}) async {
  const damaged = FormatException('This backup is damaged.');
  if (includesBlobs && media is! Map) throw damaged;
  final ids = <String>{
    for (final note in notes)
      if (!note.locked) ...noteBlobIds(note.document),
  };
  if (includesBlobs && media is Map) {
    // The backup named these gaps when it was made. Any other gap is damage.
    ids.removeWhere((id) => missing.contains(id) && !media.containsKey(id));
  }
  if (ids.isEmpty) return;
  if (!includesBlobs || media is! Map || !ids.every((id) => isBlob(media[id]))) throw damaged;
  final store = await binaries.store;
  if (store == null) throw const FormatException('Note media is unavailable');
  for (final id in ids) {
    final Uint8List bytes;
    try {
      bytes = await readBlob(media[id]);
    } on FormatException {
      throw damaged;
    }
    if (store case final BackupBlobAccess access) {
      if (!await access.putBackupBlob(id, bytes)) throw damaged;
    } else {
      if (await blobIdFor(bytes) != id) throw damaged;
      await store.put(bytes);
    }
  }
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
