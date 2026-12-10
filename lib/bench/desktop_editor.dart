import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui' show FramePhase;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../data/store.dart';
import '../ui/editor/note_editor_screen.dart';
import 'driver.dart';
import 'metrics.dart';
import 'scenarios.dart';

@JS('raynotesEditorBench')
external set _bench(JSFunction value);

@JS('raynotesEditorFrame')
external void _frame();

Future<void> runDesktopEditorBench(BenchDriver driver, NotesStore store) async {
  await driver.widget('populated Folders page', foldersReady, hittable: true);
  EditorState? editor;
  final frames = <List<double>>[];
  driver.binding.addTimingsCallback((batch) {
    for (final frame in batch) {
      frames.add([
        frame.timestampInMicroseconds(FramePhase.buildStart) / 1000,
        frame.buildDuration.inMicroseconds / 1000,
      ]);
    }
  });

  bool framePending = false;
  void reportFrame() {
    if (framePending) return;
    framePending = true;
    driver.binding.addPostFrameCallback((_) {
      framePending = false;
      _frame();
    });
  }

  Future<String> run(String command, String argument) async {
    if (command == 'open') {
      final navigator = raynotesNavigator!;
      final id = 'bench-note-$argument';
      final route = CupertinoPageRoute<void>(builder: (_) => NoteEditorScreen(noteId: id));
      final done = navigator.push(route);
      final screen = await driver.widget('editor screen', (w) => w is NoteEditorScreen);
      final surface = await driver.widget('editor', (w) => w is AppFlowyEditor, below: screen);
      editor = (surface.widget as AppFlowyEditor).editorState;
      editor!.selectionNotifier.addListener(reportFrame);
      final changes = editor!.transactionStream.listen((event) {
        if (event.$1 == TransactionTime.after && event.$2.operations.isNotEmpty) reportFrame();
      });
      done.whenComplete(() => changes.cancel());
      await driver.until('editor transition', () => route.animation?.isCompleted ?? false);
      await driver.binding.endOfFrame;
      return id;
    }
    if (command == 'close') {
      final navigator = raynotesNavigator!;
      await navigator.maybePop();
      await driver.until('editor close', () => driver.find((w) => w is NoteEditorScreen) == null);
      editor = null;
      await driver.binding.endOfFrame;
      return '';
    }
    if (command == 'frames') return jsonEncode(frames);
    if (command == 'saved') {
      return (await store.note('bench-note-$argument'))!.plainText;
    }
    final state = editor!;
    final selection = state.selection;
    if (command == 'state') {
      return jsonEncode({
        'selection': selection?.toJson(),
        'firstBody': state.getNodeAtPath([1])?.delta?.toPlainText(),
        'blocks': state.document.root.children.length,
        'bodyDelta': state.getNodeAtPath([1])?.attributes['delta'],
        'checklist': state.getNodeAtPath([2])?.attributes['checked'],
        'table': state.getNodeAtPath([3, 0, 0])?.delta?.toPlainText(),
      });
    }
    final data = jsonDecode(argument) as List<dynamic>;
    final path = (data[0] as List<dynamic>).cast<int>();
    final position = Position(path: path, offset: data[1] as int);
    if (command == 'place') {
      state.selection = Selection.collapsed(position);
      await driver.binding.endOfFrame;
      return '';
    }
    if (command == 'point') {
      final node = state.getNodeAtPath(path)!;
      final box = node.renderBox!;
      final rect = node.selectable!.getCursorRectInPosition(position, shiftWithBaseOffset: true)!;
      final offset = box.localToGlobal(rect.center);
      return jsonEncode([offset.dx, offset.dy]);
    }
    throw ArgumentError.value(command);
  }

  _bench = ((JSString command, JSString argument) => run(
    command.toDart,
    argument.toDart,
  ).then((value) => value.toJS).toJS).toJS;
  emitBench({'event': 'editor_ready'});
}
