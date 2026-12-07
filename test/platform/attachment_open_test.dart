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

  test('relock asks Android to revoke open grants and drops the copy', () async {
    final opened = Completer<void>();
    final closed = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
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

  test('a relock before the cache is available cancels the export', () async {
    final directory = Completer<Directory>();
    attachments = AttachmentOpens(cacheDirectory: () => directory.future);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'closeAttachments');
      return null;
    });
    final opening = attachments.open('example.txt', bytes);
    await attachments.closeAll();
    directory.complete(cache);
    expect(await opening, isTrue);
    expect(await files(), isEmpty);
  });
}
