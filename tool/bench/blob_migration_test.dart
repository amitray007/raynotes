import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/bench/photos.dart';
import 'package:raynotes/data/blobs/blob_migration.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_io.dart';

const _notes = 200;
const _photoBytes = 300000;

void main() {
  test('measures reopening the same 200-photo database with and without inline media', () async {
    final dir = await Directory.systemTemp.createTemp('raynotes-blob-bench-');
    addTearDown(() => dir.delete(recursive: true));
    final before = '${dir.path}/before.db';
    final after = '${dir.path}/after.db';
    final photos = benchPhotos.map(base64Decode).toList();

    final source = await databaseFactoryIo.openDatabase(before);
    try {
      final store = await NotesStore.open(source);
      for (var i = 0; i < _notes; i++) {
        final photo = _padJpeg(photos[i % photos.length], i);
        await store.createNote(
          document: {
            'document': {
              'type': 'page',
              'children': [
                {
                  'type': 'image',
                  'data': {'url': base64Encode(photo)},
                },
              ],
            },
          },
        );
      }
    } finally {
      await source.close();
    }
    await File(before).copy(after);
    final originalSize = await File(before).length();

    final rewritten = await databaseFactoryIo.openDatabase(after);
    final blobs = await FileBlobStore.open(dir);
    final migration = Stopwatch()..start();
    try {
      final store = await NotesStore.open(rewritten);
      expect(await BlobMigration(store, blobs).run(), isTrue);
    } finally {
      await rewritten.close();
    }
    migration.stop();
    final compactedSize = await File(after).length();
    expect(compactedSize, lessThan(originalSize));
    expect(await blobs.list(), hasLength(_notes));

    await _openMillis(before);
    await _openMillis(after);
    final beforeMs = <double>[];
    final afterMs = <double>[];
    for (var i = 0; i < 5; i++) {
      beforeMs.add(await _openMillis(before));
      afterMs.add(await _openMillis(after));
    }
    debugPrint('Before: $originalSize bytes, open ${_spread(beforeMs)}');
    debugPrint('After:  $compactedSize bytes, open ${_spread(afterMs)}');
    debugPrint('Migration and compaction: ${migration.elapsedMilliseconds} ms');
  }, timeout: const Timeout(Duration(minutes: 5)));
}

Future<double> _openMillis(String path) async {
  final clock = Stopwatch()..start();
  final db = await databaseFactoryIo.openDatabase(path);
  try {
    await NotesStore.open(db);
    return clock.elapsedMicroseconds / 1000;
  } finally {
    await db.close();
  }
}

String _spread(List<double> samples) {
  samples.sort();
  String ms(double time) => time.toStringAsFixed(1);
  return '${ms(samples[2])} ms median (${ms(samples.first)}-${ms(samples.last)} ms)';
}

// Pad the fixture with JPEG comment segments. The note number in each segment
// gives every photo a distinct hash without changing the decoded image.
Uint8List _padJpeg(Uint8List photo, int note) {
  final end = photo.length - 2;
  final bytes = BytesBuilder(copy: false)..add(Uint8List.sublistView(photo, 0, end));
  var remaining = _photoBytes - photo.length;
  while (remaining > 0) {
    final size = math.min(remaining, 65000);
    final chunk = Uint8List(size);
    ByteData.sublistView(chunk)
      ..setUint16(0, 0xfffe)
      ..setUint16(2, size - 2)
      ..setUint32(4, note);
    bytes.add(chunk);
    remaining -= size;
  }
  bytes.add(Uint8List.sublistView(photo, end));
  return bytes.takeBytes();
}
