import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/platform/attachment_open.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('raynotes/android');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory cache;
  late AttachmentOpens attachments;
  final bytes = Uint8List.fromList([0, 17, 255]);

  Future<List<FileSystemEntity>> files() =>
      Directory('${cache.path}/attachment-opens').list(recursive: true).toList();

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('raynotes-open-test-');
    attachments = AttachmentOpens(cacheDirectory: () async => cache);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await cache.delete(recursive: true);
  });

  for (final outcome in [true, false, null]) {
    test('attachment open removes the plaintext copy after viewer result $outcome', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'clearStaleAttachments') return null;
        expect(call.method, 'openAttachment');
        final file = File(call.arguments as String);
        expect(file.path, endsWith('/example.txt'));
        expect(await file.readAsBytes(), bytes);
        if (outcome == null) throw PlatformException(code: 'viewer');
        return outcome;
      });

      final opening = attachments.open('example.txt', bytes);
      if (outcome == null) {
        await expectLater(opening, throwsA(isA<PlatformException>()));
      } else {
        expect(await opening, outcome);
      }
      expect(await files(), isEmpty);
    });
  }

  test('an export waits for the startup cleanup before writing a copy', () async {
    final cleaning = Completer<void>();
    final releaseCleanup = Completer<void>();
    final old = await File('${cache.path}/attachment-opens/open-old/example.txt')
        .create(recursive: true);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'clearStaleAttachments') {
        cleaning.complete();
        await releaseCleanup.future;
        await old.parent.delete(recursive: true);
        return null;
      }
      expect(call.method, 'openAttachment');
      expect(await File(call.arguments as String).readAsBytes(), bytes);
      return true;
    });

    final cleanup = attachments.clearStale();
    await cleaning.future;
    final opening = attachments.open('example.txt', bytes);
    expect(await files(), hasLength(2));
    releaseCleanup.complete();
    await cleanup;
    expect(await opening, isTrue);
    expect(await files(), isEmpty);
  });

  test('relock asks Android to revoke open grants and drops the copy', () async {
    final opened = Completer<void>();
    final closed = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'clearStaleAttachments':
          return null;
        case 'openAttachment':
          expect(await File(call.arguments as String).readAsBytes(), bytes);
          opened.complete();
          return closed.future;
        case 'closeAttachments':
          closed.complete(true);
          return null;
        default:
          fail('Unexpected method ${call.method}');
      }
    });

    final opening = attachments.open('example.txt', bytes);
    await opened.future;
    expect(await files(), isNotEmpty);
    await attachments.closeAll();
    expect(await opening, isTrue);
    expect(await files(), isEmpty);
  });

  test('a relock while loading attachment bytes cancels the open', () async {
    final loading = Completer<Uint8List>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'closeAttachments');
      return null;
    });

    final opening = attachments.open('example.txt', loading.future);
    await attachments.closeAll();
    loading.complete(bytes);
    expect(await opening, isTrue);
    expect(await Directory('${cache.path}/attachment-opens').exists(), isFalse);
  });

  test('a relock before the cache is available cancels the export', () async {
    final directory = Completer<Directory>();
    attachments = AttachmentOpens(cacheDirectory: () => directory.future);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'clearStaleAttachments') return null;
      expect(call.method, 'closeAttachments');
      return null;
    });
    final opening = attachments.open('example.txt', bytes);
    await attachments.clearStale();
    await attachments.closeAll();
    directory.complete(cache);
    expect(await opening, isTrue);
    expect(await files(), isEmpty);
  });
}
