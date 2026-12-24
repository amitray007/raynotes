import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:path_provider/path_provider.dart';

import 'binary_ref.dart';
import 'blob_store.dart';

Future<BlobStore> openBlobStore() async =>
    FileBlobStore.open(await getApplicationSupportDirectory());

Future<T> withOriginBlobLock<T>(Future<T> Function() job) => job();

class FileBlobStore implements BlobStore, BackupBlobAccess {
  FileBlobStore._(this._directory);

  final Directory _directory;
  final _writes = BlobJobQueue();

  static Future<FileBlobStore> open(Directory support) async {
    final directory = await Directory('${support.path}/blobs').create(recursive: true);
    return FileBlobStore._(directory);
  }

  File _file(String id) => File('${_directory.path}/$id');

  @override
  Future<String> put(Uint8List bytes) async {
    checkBlobSize(bytes.length);
    final content = Uint8List.fromList(bytes);
    final id = await hashBlob(content);
    await _write(id, content);
    return '${BinaryRef.prefix}$id';
  }

  @override
  Future<bool> putBackupBlob(String id, Uint8List bytes) async {
    checkBlobSize(bytes.length);
    if (await hashBlob(bytes) != id) return false;
    await _write(id, bytes);
    return true;
  }

  Future<void> _write(String id, Uint8List content) => _writes.run(() async {
    final file = _file(id);
    if (await _holds(file, content)) {
      // A writer can reuse an old blob before its note starts referencing it.
      await file.setLastModified(DateTime.now());
    } else {
      final temp = await _directory.createTemp('.write-');
      try {
        final pending = await File('${temp.path}/blob').writeAsBytes(content, flush: true);
        await pending.rename(file.path);
      } finally {
        await temp.delete(recursive: true);
      }
    }
  });

  /// False for a damaged file too, so that the good bytes replace it.
  Future<bool> _holds(File file, Uint8List content) async {
    try {
      return await file.length() == content.length && listEquals(await file.readAsBytes(), content);
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<int?> byteLength(String ref) async {
    final id = BinaryRef.idOf(ref);
    if (id == null) return null;
    final stat = await _file(id).stat();
    return stat.type == FileSystemEntityType.file ? stat.size : null;
  }

  @override
  Future<Uint8List?> get(String ref) async {
    final id = BinaryRef.idOf(ref);
    if (id == null) return null;
    try {
      return await _file(id).readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<bool> has(String ref) async {
    final id = BinaryRef.idOf(ref);
    return id != null && await _file(id).exists();
  }

  @override
  Future<void> delete(String ref) => _writes.run(() async {
    final id = BinaryRef.idOf(ref);
    if (id != null) await _delete(_file(id));
  });

  @override
  Future<void> deleteIfOlderThan(String ref, DateTime cutoff) => _writes.run(() async {
    final id = BinaryRef.idOf(ref);
    if (id == null) return;
    final file = _file(id);
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.file && stat.modified.isBefore(cutoff)) {
      await _delete(file);
    }
  });

  Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on PathNotFoundException {
      return;
    }
  }

  @override
  Future<List<String>> list() async => [
    await for (final entry in _directory.list(followLinks: false))
      if (entry is File)
        if (BinaryRef.idOf('${BinaryRef.prefix}${entry.uri.pathSegments.last}') case final id?)
          '${BinaryRef.prefix}$id',
  ];
}
