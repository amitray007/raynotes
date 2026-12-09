import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_store_indexed_db.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/l10n/delegates.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/editor/attachments.dart';
import 'package:raynotes/ui/editor/note_editor_screen.dart';
import 'package:raynotes/ui/editor/note_options.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:share_plus/share_plus.dart' show XFile;

import '../support/test_blobs.dart';

const _picker = MethodChannel('plugins.flutter.io/image_picker');
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg==',
);

void main() {
  for (final (source, index) in [(AttachSource.camera, 0), (AttachSource.photo, 1)]) {
    testWidgets('${source.name} inserts stored photo bytes', (tester) async {
      final fixture = await _launch(tester);
      final photo = fixture.write('photo.png', _png);
      _mock(tester, _picker, (call) {
        expect(call.method, 'pickImage');
        expect((call.arguments as Map)['source'], index);
        return photo.path;
      });

      await tester.runAsync(() => fixture.addAttachment(source));
      await tester.pump();
      final value =
          fixture.editor.document.root.children
                  .singleWhere((node) => node.type == ImageBlockKeys.type)
                  .attributes[ImageBlockKeys.url]
              as String;
      await tester.runAsync(() => expectWrittenBinary(value, fixture.blobs, _png));
    });
  }

  for (final source in [AttachSource.file, AttachSource.scan, AttachSource.record]) {
    testWidgets('${source.name} inserts stored attachment bytes with its name and size', (
      tester,
    ) async {
      final fixture = await _launch(tester);
      final bytes = Uint8List.fromList([0, 17, 255]);
      switch (source) {
        case AttachSource.file:
          final file = fixture.write('report.dat', bytes);
          _mockFilePicker(XFile(file.path, name: 'report.dat'));
        case AttachSource.scan:
          final file = fixture.write('document.pdf', bytes);
          _mock(tester, const MethodChannel('google_mlkit_document_scanner'), (call) {
            if (call.method == 'vision#closeDocumentScanner') return null;
            expect(call.method, 'vision#startDocumentScanner');
            return {
              'pdf': {'pageCount': 1, 'uri': file.uri.toString()},
            };
          });
        case AttachSource.record:
          _mockRecording(tester, fixture.directory, bytes);
        default:
          fail('Expected a file attachment source');
      }
      if (source == AttachSource.record) {
        var done = false;
        final capture = fixture.addAttachment(source).whenComplete(() => done = true);
        await _pumpUntil(tester, () => find.text('Stop and Attach').evaluate().isNotEmpty);
        await tester.tap(find.text('Stop and Attach'));
        await _pumpUntil(tester, () => done);
        await capture;
      } else {
        await tester.runAsync(() => fixture.addAttachment(source));
        await tester.pump();
      }
      final attributes = fixture.editor.document.root.children
          .singleWhere((node) => node.type == attachmentBlockType)
          .attributes;
      final attachment = NoteAttachment.fromAttributes(attributes)!;
      expect(attachment.size, bytes.length);
      expect(
        attachment.name,
        endsWith(switch (source) {
          AttachSource.scan => '.pdf',
          AttachSource.record => 'Recording.m4a',
          _ => 'report.dat',
        }),
      );
      await tester.runAsync(
        () => expectWrittenBinary(attachment.encodedBytes, fixture.blobs, bytes),
      );
    });
  }

  testWidgets('an oversized attachment shows the file limit and does not write', (tester) async {
    final fixture = await _launch(tester);
    final file = fixture.write('report.dat', Uint8List(1));
    file.openSync(mode: FileMode.append)
      ..truncateSync(25000001)
      ..closeSync();
    _mockFilePicker(XFile(file.path, name: 'report.dat'));

    await tester.runAsync(() => fixture.addAttachment(AttachSource.file));
    await tester.pump();

    expect(find.text('File exceeds 10 MB'), findsOneWidget);
    expect(
      fixture.editor.document.root.children.where((node) => node.type == attachmentBlockType),
      isEmpty,
    );
    expect(await tester.runAsync(fixture.blobs.list), isEmpty);
  });

  testWidgets('cover gallery stores the picked bytes', (tester) async {
    final fixture = await _launch(tester);
    final photo = fixture.write('cover.png', _png);
    _mock(tester, _picker, (_) => photo.path);

    ({String? photo})? selected;
    var done = false;
    final result =
        choosePageCover(
          fixture.context,
          fixture.editor.document.root,
          fixture.binaries.storeBinary,
        ).then((result) {
          selected = result;
          done = true;
        });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from Gallery'));
    await _pumpUntil(tester, () => done);
    await result;
    await tester.runAsync(() => expectWrittenBinary(selected!.photo!, fixture.blobs, _png));
  });

  testWidgets('page background stores the source and generated blur', (tester) async {
    final fixture = await _launch(tester);
    final photo = fixture.write('background.png', _png);
    _mock(tester, _picker, (_) => photo.path);

    var done = false;
    final result = choosePagePhoto(
      fixture.context,
      null,
      fixture.binaries.storeBinary,
    ).whenComplete(() => done = true);
    await _pumpUntil(tester, () => find.text('Done').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    final slider = tester.widget<CupertinoSlider>(find.byType(CupertinoSlider).first);
    slider.onChanged!(4);
    slider.onChangeEnd!(4);
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          tester.widget<CupertinoButton>(find.widgetWithText(CupertinoButton, 'Done')).onPressed !=
          null,
    );
    expect(await tester.runAsync(fixture.blobs.list), isEmpty);
    await tester.tap(find.text('Done'));
    await _pumpUntil(tester, () => done);
    await tester.pumpAndSettle();

    final stored = (await result)!;
    expect(stored['blur'], 4.0);
    final blurred = stored['blurred'] as String;
    await tester.runAsync(() async {
      await expectWrittenBinary(stored['source'] as String, fixture.blobs, _png);
      final bytes = (await fixture.binaries.loadBinary(blurred))!;
      expect(bytes.take(8), _png.take(8));
      await expectWrittenBinary(blurred, fixture.blobs, bytes);
    });
  });

  testWidgets('the slash menu rejects an image above 25 MB at selection', (tester) async {
    final fixture = await _launch(tester, openEditor: true);
    final bytes = Uint8List(25000001);
    _mockFilePicker(XFile.fromData(bytes, name: 'oversized.png'));
    final state = fixture.editor;
    state.selection = Selection.collapsed(Position(path: [0], offset: 1));
    showImageMenu(
      Overlay.of(fixture.context),
      state,
      SelectionMenu(context: fixture.context, editorState: state, selectionMenuItems: []),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppFlowyEditorL10n.current.chooseImage));
    await tester.pump();

    expect(find.text('Photo is too large'), findsOneWidget);
    expect(state.document.root.children.where((node) => node.type == ImageBlockKeys.type), isEmpty);
    expect(await tester.runAsync(fixture.blobs.list), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('AppFlowy image upload stores picker bytes through the editor hook', (tester) async {
    final fixture = await _launch(tester);
    _mockFilePicker(XFile.fromData(_png, name: 'slash.png'));
    final state = fixture.editor;
    state.selection = Selection.collapsed(Position(path: [0], offset: 1));
    showImageMenu(
      Overlay.of(fixture.context),
      state,
      SelectionMenu(context: fixture.context, editorState: state, selectionMenuItems: []),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppFlowyEditorL10n.current.chooseImage));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, AppFlowyEditorL10n.current.upload));
    await _pumpUntil(
      tester,
      () => state.document.root.children.any((node) => node.type == ImageBlockKeys.type),
    );
    await tester.pumpAndSettle();
    final value =
        state.document.root.children
                .singleWhere((node) => node.type == ImageBlockKeys.type)
                .attributes[ImageBlockKeys.url]
            as String;
    await tester.runAsync(() => expectWrittenBinary(value, fixture.blobs, _png));
  });
}

void _mockFilePicker(XFile file) {
  final original = FilePickerPlatform.instance;
  FilePickerPlatform.instance = _Picker(file);
  addTearDown(() => FilePickerPlatform.instance = original);
}

class _Picker extends FilePickerPlatform {
  _Picker(this.file);
  final XFile file;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _PickedFile(file);
}

final class _PickedFile extends PlatformFile {
  _PickedFile(this.xFile);

  @override
  final XFile xFile;

  @override
  String get name => xFile.name;

  @override
  Uri get uri => Uri.file(xFile.path);

  @override
  Future<int> length() => xFile.length();

  @override
  int? lengthSync() => null;

  @override
  Future<Uint8List> readAsBytes() => xFile.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() => xFile.openRead();
}

void _mock(WidgetTester tester, MethodChannel channel, Object? Function(MethodCall) call) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (method) async => call(method));
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

void _mockRecording(WidgetTester tester, Directory directory, Uint8List bytes) {
  String? output;
  _mock(tester, const MethodChannel('plugins.flutter.io/path_provider'), (_) => directory.path);
  _mock(tester, const MethodChannel('com.llfbandit.record/messages'), (call) {
    switch (call.method) {
      case 'create':
        final id = (call.arguments as Map)['recorderId'];
        _mock(tester, MethodChannel('com.llfbandit.record/events/$id'), (_) => null);
        return null;
      case 'hasPermission':
        return true;
      case 'start':
        output = (call.arguments as Map)['path'] as String;
        File(output!).writeAsBytesSync(bytes);
        return null;
      case 'stop':
        return output;
      default:
        return null;
    }
  });
}

class _Fixture {
  _Fixture(this.directory, this.blobs, this.binaries, this.editor, this.context);

  final Directory directory;
  final IndexedDbBlobStore blobs;
  final BinaryResolver binaries;
  final EditorState editor;
  final BuildContext context;

  File write(String name, Uint8List bytes) =>
      File('${directory.path}/$name')..writeAsBytesSync(bytes);

  Future<void> addAttachment(AttachSource source) =>
      attach(context, editor, source, () => true, binaries.storeBinary);
}

Future<_Fixture> _launch(WidgetTester tester, {bool openEditor = false}) async {
  final (directory, blobs, store, noteId) = (await tester.runAsync(() async {
    final directory = await Directory.systemTemp.createTemp('raynotes-writers-');
    addTearDown(() => directory.delete(recursive: true));
    final blobs = await openTestBlobs();
    final db = await newDatabaseFactoryMemory().openDatabase('writer-ui.db');
    addTearDown(db.close);
    final store = await NotesStore.open(db, binaries: BinaryResolver(store: Future.value(blobs)));
    await store.setReduceTransparency(true);
    final note = openEditor
        ? await store.createNote(document: noteDocumentFromLines(['Title']))
        : null;
    return (directory, blobs, store, note?.id);
  }))!;
  final sync = SyncEngine(store);
  final locker = NoteLocker(iterations: 1);
  addTearDown(sync.dispose);
  addTearDown(locker.dispose);
  late BuildContext context;
  await tester.pumpWidget(
    AppScope(
      store: store,
      sync: sync,
      locker: locker,
      binaries: store.binaries,
      child: MaterialApp(
        theme: notesTheme(Brightness.light),
        localizationsDelegates: localizationsDelegates,
        home: noteId == null
            ? Scaffold(
                body: Builder(
                  builder: (inner) {
                    context = inner;
                    return const SizedBox();
                  },
                ),
              )
            : NoteEditorScreen(noteId: noteId),
      ),
    ),
  );
  if (openEditor) {
    final view = find.byType(AppFlowyEditor);
    await _pumpUntil(tester, () => view.evaluate().isNotEmpty);
    final editor = tester.widget<AppFlowyEditor>(view).editorState;
    return _Fixture(directory, blobs, store.binaries, editor, tester.element(view));
  }
  final editor = EditorState(
    document: Document(
      root: pageNode(children: [paragraphNode(text: 'Title')]),
    ),
    encodeImageBytes: store.binaries.storeBinary,
  );
  addTearDown(editor.dispose);
  return _Fixture(directory, blobs, store.binaries, editor, context);
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var frame = 0; frame < 150; frame++) {
    if (condition()) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(condition(), isTrue);
}
