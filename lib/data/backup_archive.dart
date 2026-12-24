part of 'backup.dart';

typedef _StagedBlob = ({int start, int length});

/// Parses incrementally and keeps decoded media on disk until restore has
/// checked the archive and any required passwords.
Future<int> restoreBackupStream(
  NotesStore store,
  Stream<List<int>> source, {
  Directory? temporaryDirectory,
  bool asNew = false,
  bool skipLocked = false,
  NoteLocker? locker,
  Future<bool> Function()? requestCurrentPassword,
  Future<String?> Function(Note note)? requestBackupPassword,
}) async {
  final cache = temporaryDirectory ?? await getTemporaryDirectory();
  final temp = await cache.createTemp('raynotes-restore-');
  try {
    final file = File('${temp.path}/media');
    final staging = await file.open(mode: FileMode.write);
    final archive = _ArchiveJson(staging);
    try {
      final decoder = const JsonEventDecoder().startChunkedConversion(archive);
      final utf8Sink = decoder.asUtf8Sink(false);
      await for (final chunk in source) {
        utf8Sink.add(chunk);
      }
      utf8Sink.close();
    } on FormatException {
      throw const FormatException('This is not a Raynotes backup.');
    } finally {
      await staging.close();
    }

    final blobs = await file.open();
    try {
      return await _restoreBackup(
        store,
        archive.root,
        readBlob: (value) async {
          final (:start, :length) = value as _StagedBlob;
          await blobs.setPosition(start);
          return blobs.read(length);
        },
        isBlob: (value) => value is _StagedBlob,
        asNew: asNew,
        skipLocked: skipLocked,
        locker: locker,
        requestCurrentPassword: requestCurrentPassword,
        requestBackupPassword: requestBackupPassword,
      );
    } finally {
      await blobs.close();
    }
  } finally {
    await temp.delete(recursive: true);
  }
}

/// Builds the metadata tree from JSON events. Only the root's blobs object uses
/// disk-backed values. The JSON parser handles escaping, numbers and validation.
class _ArchiveJson implements Sink<List<JsonEvent>> {
  _ArchiveJson(this.staging);

  final RandomAccessFile staging;
  final _parents = <_JsonContainer>[];
  Object? root;
  int _offset = 0;

  @override
  void add(List<JsonEvent> events) {
    for (final event in events) {
      switch (event.type) {
        case JsonEventType.beginObject:
          _parents.add(
            _JsonContainer(
              <String, Object?>{},
              blobs: _parents.length == 1 && _parents.single.key == 'blobs',
            ),
          );
        case JsonEventType.beginArray:
          _parents.add(_JsonContainer(<Object?>[]));
        case JsonEventType.endObject || JsonEventType.endArray:
          final parent = _parents.removeLast();
          if (_parents.isEmpty) {
            root = parent.value;
          } else {
            _parents.last.child = parent.value;
          }
        case JsonEventType.propertyName:
          _parents.last.key = event.value as String;
        case JsonEventType.propertyValue || JsonEventType.arrayElement:
          final parent = _parents.last;
          final Object? value = parent.child ?? event.value;
          parent.child = null;
          switch (parent.value) {
            case final Map<String, Object?> map:
              map[parent.key!] = parent.blobs ? _stageBlob(value) : value;
            case final List<Object?> list:
              list.add(value);
          }
      }
    }
  }

  _StagedBlob? _stageBlob(Object? value) {
    if (value is! String) return null;
    final Uint8List bytes;
    try {
      bytes = base64Decode(value);
    } on FormatException {
      // Unreferenced extras are ignored, including malformed extras.
      return null;
    }
    staging.writeFromSync(bytes);
    final blob = (start: _offset, length: bytes.length);
    _offset += bytes.length;
    return blob;
  }

  @override
  void close() {}
}

class _JsonContainer {
  _JsonContainer(this.value, {this.blobs = false});

  final Object value;
  final bool blobs;
  String? key;
  Object? child;
}
