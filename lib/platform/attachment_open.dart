import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

final attachmentOpens = AttachmentOpens();

/// Holds a plaintext cache copy only while the Android viewer can open it.
class AttachmentOpens {
  AttachmentOpens({
    this.cacheDirectory = getTemporaryDirectory,
    this.channel = const MethodChannel('raynotes/android'),
  });

  final Future<Directory> Function() cacheDirectory;
  final MethodChannel channel;
  int _generation = 0;
  Future<void>? _cleanup;

  Future<void> clearStale() => _cleanup ??= _clearStale();

  Future<void> _clearStale() async {
    try {
      await channel.invokeMethod<void>('clearStaleAttachments');
    } catch (_) {
      _cleanup = null;
      rethrow;
    }
  }

  Future<bool> open(String name, FutureOr<Uint8List> bytes) async {
    final generation = _generation;
    final content = bytes is Uint8List ? bytes : await bytes;
    if (generation != _generation) return true;
    // Cleanup can delete any old export, so finish before creating a new one.
    await clearStale();
    if (generation != _generation) return true;
    final cache = await cacheDirectory();
    final root = await Directory('${cache.path}/attachment-opens').create();
    if (generation != _generation) return true;
    final directory = await root.createTemp('open-');
    try {
      if (generation != _generation) return true;
      final file = await File('${directory.path}/$name').writeAsBytes(content);
      if (generation != _generation) return true;
      return (await channel.invokeMethod<bool>('openAttachment', file.path)) ?? false;
    } finally {
      // Android revokes the grant and removes the copy before replying.
      // Failed calls and writes that raced with a relock also end up here.
      try {
        await directory.delete(recursive: true);
      } on PathNotFoundException {
        // The viewer already released the copy.
      }
    }
  }

  /// Invalidates writes already in progress and revokes current viewer grants.
  Future<void> closeAll() async {
    _generation++;
    await channel.invokeMethod<void>('closeAttachments');
  }
}
