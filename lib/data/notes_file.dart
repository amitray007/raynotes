import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:isolate';

import 'package:sembast/sembast.dart';
// Sembast has no public hook for its file handling.
// ignore_for_file: implementation_imports
import 'package:sembast/src/database_impl.dart' show SembastDatabase;
import 'package:sembast/src/database_open_helper.dart' show DatabaseOpenHelper;
import 'package:sembast/src/io/database_factory_io.dart';
import 'package:sembast/src/sembast_fs.dart' show FsDatabaseStorage;
import 'package:sembast/src/storage.dart';

import 'storage_health.dart';

const _header = '{"version":1,"sembast":1}';
const _unseen = '.new';

/// Opens the notes file at [path], one JSON row per line.
///
/// Sembast deletes a file with a damaged first line, drops damaged rows for
/// good when it rewrites the file, and forgets a row it could not append. This
/// keeps a copy of a damaged file and writes late rows when the disk allows it.
Future<Database> openNotesFile(
  String path,
  StorageHealth health, {
  Duration retryAfter = const Duration(seconds: 5),
}) async {
  // A notes file starts with its header, so an empty one lost its content.
  final file = io.File(path);
  if (await file.exists() && await file.length() == 0) await _setAside(path);

  final factory = _NotesFileFactory(health, retryAfter);
  final database = await factory.openDatabase(path);
  final storage = factory.storage!;
  if (storage._skipped) await database.compact();
  await storage._prepareEnd();
  health
    ..attach(database)
    ..markSeen = () async {
      for (final copy in await _unseenCopies(path)) {
        await copy.rename(copy.path.substring(0, copy.path.length - _unseen.length));
      }
    };
  if ((await _unseenCopies(path)).isNotEmpty) health.damaged = true;
  return database;
}

/// Renames the damaged file. The ending stays until the user knows about it.
Future<void> _setAside(String path) =>
    io.File(path).rename('$path.damaged-${DateTime.now().millisecondsSinceEpoch}$_unseen');

Future<List<io.File>> _unseenCopies(String path) async => [
  await for (final entry in io.File(path).parent.list())
    if (entry is io.File && entry.path.startsWith('$path.damaged-'))
      if (entry.path.endsWith(_unseen)) entry,
];

/// Whether a row before the last one is unreadable, or the header is. A torn
/// last row is only a save that the system cut off.
Future<bool> _isDamaged(String path) => Isolate.run(() {
  final bytes = io.File(path).readAsBytesSync();
  var first = true;
  for (var start = 0; start < bytes.length;) {
    final end = bytes.indexOf(0x0a, start);
    if (end < 0) return first;
    final row = _decode(bytes, start, end);
    if (first ? row?.containsKey('sembast') != true : row == null) {
      final last = end + 1 == bytes.length;
      return first || !last;
    }
    first = false;
    start = end + 1;
  }
  return false;
});

/// The end of the last complete line, and whether the text after it is a whole
/// row that only misses its line break.
Future<({int length, bool row})> _tailOf(String path) => Isolate.run(() {
  final bytes = io.File(path).readAsBytesSync();
  final length = bytes.lastIndexOf(0x0a) + 1;
  return (length: length, row: _decode(bytes, length, bytes.length) != null);
});

Map<String, Object?>? _decode(List<int> bytes, int start, int end) {
  try {
    return _row(utf8.decoder.convert(bytes, start, end));
  } on FormatException {
    return null;
  }
}

/// The row on a line, or null when Sembast can't use the line.
Map<String, Object?>? _row(String line) {
  try {
    final row = jsonDecode(line);
    if (row is! Map<String, Object?>) return null;
    final isRow = row.containsKey('key') && (row.containsKey('value') || row['deleted'] == true);
    return isRow || row.containsKey('version') ? row : null;
  } on FormatException {
    return null;
  }
}

/// A quick test for the lines that Sembast writes; Sembast parses them itself.
bool _looksLikeRow(String line) =>
    line.startsWith('{"key":') && (line.contains('"value":') || line.contains('"deleted":true'));

class _NotesFileFactory extends DatabaseFactoryIo {
  _NotesFileFactory(this._health, this._retryAfter);

  final StorageHealth _health;
  final Duration _retryAfter;
  _NotesStorage? storage;

  @override
  SembastDatabase newDatabase(DatabaseOpenHelper openHelper) => SembastDatabase(
    openHelper,
    storage = _NotesStorage(fs, openHelper.path, _health, _retryAfter),
  );
}

class _NotesStorage extends FsDatabaseStorage {
  _NotesStorage(super.fs, super.path, this._health, this._retryAfter);

  final StorageHealth _health;
  final Duration _retryAfter;

  /// Whether the file on the disk is still the one from before this start.
  bool _original = true;

  /// Whether the file holds a line that the database did not get.
  bool _skipped = false;

  /// Rows that did not fit on the disk, the newest version of each.
  final _unwritten = <String, String>{};
  Timer? _retry;

  /// Where the next row goes when the file ends with a row written in part.
  int? _goodLength;

  /// What the next row starts with when the last one misses its line break.
  String _lineBreak = '';
  Future<void> _tail = Future.value();

  io.File get _file => io.File(path);

  /// Sembast knows only its own calls. A retry must not meet a file swap.
  Future<T> _inTurn<T>(Future<T> Function() job) {
    final result = _tail.then((_) => job());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Prepares the end of the file for the first new row.
  Future<void> _prepareEnd() async {
    final file = await _file.open();
    try {
      final length = await file.length();
      if (length == 0) return;
      await file.setPosition(length - 1);
      if (await file.readByte() == 0x0a) return;
    } finally {
      await file.close();
    }
    final tail = await _tailOf(path);
    if (tail.row) {
      _lineBreak = '\n';
    } else {
      _goodLength = tail.length;
    }
  }

  @override
  Stream<String> readLines() => _readable(super.readLines());

  /// Sembast reads this way after a line was not UTF-8.
  @override
  Stream<String> readSafeLines() {
    _skipped = true;
    return _readable(super.readSafeLines());
  }

  /// Leaves out the lines that Sembast can't use, and gives it the header that
  /// it needs to accept the rows.
  Stream<String> _readable(Stream<String> lines) async* {
    var first = true;
    await for (final line in lines) {
      if (first && _row(line)?.containsKey('sembast') != true) {
        _skipped = true;
        yield _header;
      }
      first = false;
      if (_looksLikeRow(line) || _row(line) != null) {
        yield line;
      } else {
        _skipped = true;
      }
    }
  }

  /// Reports no failure to Sembast: the rows are committed in memory, and an
  /// editor that sees an error would save the same text as a second note.
  @override
  Future<void> appendLines(List<String> lines) => _inTurn(() async {
    if (_unwritten.isEmpty) {
      if (!await _append(lines)) _keep(lines);
    } else {
      _keep(lines);
      await _writeKept();
    }
  });

  void _keep(List<String> lines) {
    for (final line in lines) {
      final row = _row(line);
      final id = jsonEncode([row?['store'], row?['key']]);
      _unwritten
        ..remove(id)
        ..[id] = line;
    }
    _health.writesFailing.value = true;
    _retry ??= Timer.periodic(_retryAfter, (_) => _inTurn(_writeKept));
  }

  Future<void> _writeKept() async {
    if (_unwritten.isNotEmpty && await _append(_unwritten.values)) _written();
  }

  void _written() {
    _retry?.cancel();
    _retry = null;
    _goodLength = null;
    _lineBreak = '';
    _unwritten.clear();
    _health.writesFailing.value = false;
  }

  Future<bool> _append(Iterable<String> lines) async {
    try {
      final file = await _file.open(mode: io.FileMode.append);
      try {
        if (_goodLength case final length?) {
          await file.truncate(length);
          await file.setPosition(length);
        } else {
          _goodLength = await file.length();
        }
        await file.writeString('$_lineBreak${lines.join('\n')}\n');
        _goodLength = null;
        _lineBreak = '';
        return true;
      } finally {
        await file.close();
      }
    } on io.FileSystemException {
      return false;
    }
  }

  @override
  DatabaseStorage get tmpStorage => _CompactedStorage(fs, tmpPath)..isTmp = true;

  /// Puts the compacted file in place. It holds every row in memory.
  @override
  Future<bool> tmpRecover() => _inTurn(() async {
    _health.compacted = await io.File(tmpPath).exists();
    if (_original && await _file.exists() && await _isDamaged(path)) {
      _health.damaged = true;
      if (_health.compacted) await _setAside(path);
    }
    if (!_health.compacted) return false;
    await super.tmpRecover();
    _original = false;
    _written();
    return true;
  });
}

/// The file that a compaction writes. An incomplete one never replaces the
/// notes file, and it reaches the disk before it does.
class _CompactedStorage extends FsDatabaseStorage {
  _CompactedStorage(super.fs, super.path);

  @override
  Future<void> findOrCreate() async {}

  @override
  Future<DatabaseStorageSink> openAppend() async => _CompactedSink(io.File(path));
}

class _CompactedSink with DatabaseStorageSinkMixin implements DatabaseStorageSink {
  _CompactedSink(this._target);

  final io.File _target;
  io.RandomAccessFile? _output;
  bool _failed = false;

  @override
  Future<void> appendLines(List<String> lines) async {
    if (_failed) return;
    try {
      final output = _output ??= await _target.open(mode: io.FileMode.write);
      await output.writeString('${lines.join('\n')}\n');
    } on io.FileSystemException {
      _failed = true;
    }
  }

  @override
  Future<void> close() async {
    try {
      if (!_failed) await _output?.flush();
    } on io.FileSystemException {
      _failed = true;
    }
    try {
      await _output?.close();
      if (_failed) await _target.delete();
    } on io.FileSystemException {
      // The next compaction deletes it.
    }
  }
}
