import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/ui/editor/attachments.dart';
import 'package:raynotes/ui/widgets/note_photo_image.dart';
import 'package:raynotes/ui/widgets/note_row.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg==';

void main() {
  testWidgets('a stored photo paints in the note row, cover, background and image block', (
    tester,
  ) async {
    await _launch(tester, (blobs) async {
      final ref = await blobs.put(base64Decode(_png));
      return {
        'document': {
          'type': 'page',
          'data': {
            pageCoverAttribute: ref,
            pagePhotoAttribute: {'source': ref},
          },
          'children': [
            paragraphNode(text: 'Blob photos').toJson(),
            imageNode(url: ref, width: 100, height: 100).toJson(),
          ],
        },
      };
    });

    await _tap(tester, find.text('All Notes'));
    await _expectPainted(tester, find.byType(NoteRow));

    await _tap(tester, find.text('Blob photos'));
    await _expectPainted(tester, find.byType(NoteCoverImage));
    await _expectPainted(tester, find.byType(PagePhotoImage));
    await _expectPainted(tester, find.byType(ImageBlockComponentWidget));
    expect(tester.takeException(), isNull);
  });

  testWidgets('mounted cover and editor photos retry when their blob arrives', (tester) async {
    final arrivals = StreamController<String>.broadcast();
    addTearDown(arrivals.close);
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4qDLzPwAGZgKuUz/3MQAAAABJRU5ErkJggg==',
    );
    final id = (await tester.runAsync(() => blobIdFor(bytes)))!;
    late FileBlobStore store;
    await _launch(tester, (blobs) async {
      store = blobs;
      return {
        'document': {
          'type': 'page',
          'data': {pageCoverAttribute: 'rnblob:$id'},
          'children': [
            paragraphNode(text: 'Pending photo').toJson(),
            imageNode(url: 'rnblob:$id', width: 100, height: 100).toJson(),
          ],
        },
      };
    }, availableBlobs: arrivals.stream);

    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Pending photo'));
    final error = find.text(AppFlowyEditorL10n.current.imageLoadFailed);
    await _pumpUntil(tester, () => error.evaluate().isNotEmpty);
    expect(error, findsOneWidget);
    final cover = find.byType(NoteCoverImage);
    expect(_paintedInside(cover), findsNothing);

    await tester.runAsync(() => store.put(bytes));
    arrivals.add('another-blob');
    await tester.pumpAndSettle();
    expect(error, findsOneWidget);
    expect(_paintedInside(cover), findsNothing);

    arrivals.add(id);
    await _expectPainted(tester, cover);
    await _expectPainted(tester, find.byType(ImageBlockComponentWidget));
    expect(error, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening a blob attachment passes its bytes to the Android viewer', (tester) async {
    final bytes = Uint8List.fromList([0, 17, 255]);
    final directory = await _launch(tester, (blobs) async {
      final ref = await blobs.put(bytes);
      return {
        'document': {
          'type': 'page',
          'children': [
            paragraphNode(text: 'Blob attachment').toJson(),
            {
              'type': attachmentBlockType,
              'data': {'name': 'bytes.dat', 'size': 3, 'bytes': ref},
            },
          ],
        },
      };
    });

    const platform = MethodChannel('raynotes/android');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() {
      messenger.setMockMethodCallHandler(platform, null);
      messenger.setMockMethodCallHandler(paths, null);
    });
    String? openedPath;
    Uint8List? openedBytes;
    messenger.setMockMethodCallHandler(paths, (call) async {
      expect(call.method, 'getTemporaryDirectory');
      return directory.path;
    });
    messenger.setMockMethodCallHandler(platform, (call) async {
      if (call.method == 'clearStaleAttachments') return null;
      expect(call.method, 'openAttachment');
      final file = File(call.arguments as String);
      openedPath = file.path;
      openedBytes = file.readAsBytesSync();
      return true;
    });

    await _tap(tester, find.text('All Notes'));
    await _tap(tester, find.text('Blob attachment'));
    await _tap(
      tester,
      find.descendant(of: find.byType(AttachmentTile), matching: find.text('bytes.dat')),
    );
    await _tap(tester, find.text('Open'));
    await _pumpUntil(tester, () => openedPath != null && !File(openedPath!).existsSync());

    expect(openedPath, endsWith('/bytes.dat'));
    expect(openedBytes, bytes);
    expect(tester.takeException(), isNull);
  });
}

Future<Directory> _launch(
  WidgetTester tester,
  Future<Map<String, Object?>> Function(FileBlobStore blobs) document, {
  Stream<String>? availableBlobs,
}) async {
  final (directory, store, blobs) = (await tester.runAsync(() async {
    final directory = await Directory.systemTemp.createTemp('raynotes-blob-ui-');
    addTearDown(() => directory.delete(recursive: true));
    final db = await newDatabaseFactoryMemory().openDatabase('blob-ui.db');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    await store.setReduceTransparency(true);
    final blobs = await FileBlobStore.open(directory);
    await store.createNote(document: await document(blobs));
    return (directory, store, blobs);
  }))!;
  final sync = SyncEngine(store);
  final locker = NoteLocker(iterations: 1);
  addTearDown(sync.dispose);
  addTearDown(locker.dispose);
  await tester.pumpWidget(
    RaynotesApp(
      store: store,
      sync: sync,
      locker: locker,
      binaries: BinaryResolver(store: Future.value(blobs), availableBlobs: () => availableBlobs),
    ),
  );
  await tester.pumpAndSettle();
  return directory;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _expectPainted(WidgetTester tester, Finder parent) async {
  final decoded = _paintedInside(parent);
  await _pumpUntil(tester, () => decoded.evaluate().isNotEmpty);
  expect(decoded, findsOneWidget);
}

Finder _paintedInside(Finder parent) => find.descendant(
  of: parent,
  matching: find.byWidgetPredicate((widget) => widget is RawImage && widget.image != null),
);

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  // File reads and image decoding finish outside the widget test clock.
  for (var frame = 0; frame < 200 && !condition(); frame++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}
