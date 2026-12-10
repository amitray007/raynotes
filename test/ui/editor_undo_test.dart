import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/ui/note_actions.dart';
import 'package:raynotes/ui/widgets/glass.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

const _initialText = 'Original';
const _undo = NotesIcons.undo;
const _redo = NotesIcons.redo;

Finder _button(IconData icon) =>
    find.byWidgetPredicate((widget) => widget is BarIcon && widget.icon == icon);

bool _enabled(WidgetTester tester, IconData icon) =>
    tester.widget<BarIcon>(_button(icon)).onPressed != null;

Future<EditorState> _open(WidgetTester tester, {bool readOnly = false}) async {
  final (store, id) = (await tester.runAsync(() async {
    final db = await newDatabaseFactoryMemory().openDatabase('editor-undo');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    await store.setReduceTransparency(true);
    await store.setAutoSave(false);
    final note = await store.createNote(document: noteDocumentFromLines([_initialText]));
    if (readOnly) await store.setNoteOptions(note.id, readOnly: true);
    return (store, note.id);
  }))!;
  final sync = SyncEngine(store);
  final locker = NoteLocker(iterations: 1);
  addTearDown(sync.dispose);
  addTearDown(locker.dispose);
  await tester.pumpWidget(RaynotesApp(store: store, sync: sync, locker: locker));
  await tester.pumpAndSettle();
  unawaited(openNote(tester.element(find.text('All Notes')), id));
  await tester.pumpAndSettle();
  return tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
}

Future<void> _edit(WidgetTester tester, EditorState editor) async {
  final cursor = Selection.collapsed(Position(path: [0], offset: _initialText.length));
  unawaited(editor.updateSelectionWithReason(cursor, reason: SelectionUpdateReason.uiEvent));
  await tester.pumpAndSettle();
}

String _text(EditorState editor) => editor.getNodeAtPath([0])!.delta!.toPlainText();

Future<void> _insert(EditorState editor, String text) async {
  final cursor = editor.selection!.end;
  await editor.apply(
    editor.transaction
      ..insertText(editor.getNodeAtPath(cursor.path)!, cursor.offset, text)
      ..afterSelection = Selection.collapsed(cursor.copyWith(offset: cursor.offset + text.length)),
  );
}

Future<void> _chord(WidgetTester tester, LogicalKeyboardKey key, {bool shift = false}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('editing buttons follow undo, redo and a new typing burst', (tester) async {
    final editor = await _open(tester);
    expect(_button(_undo), findsNothing);
    expect(_button(_redo), findsNothing);
    await _edit(tester, editor);
    expect(_enabled(tester, _undo), isFalse);
    expect(_enabled(tester, _redo), isFalse);

    await _insert(editor, ' a');
    await tester.pump(const Duration(milliseconds: 125));
    await _insert(editor, 'b');
    await tester.pump(const Duration(milliseconds: 125));
    await _insert(editor, 'c');
    await tester.pump(const Duration(milliseconds: 501));
    await _insert(editor, '!');
    await tester.pump();

    expect(_enabled(tester, _undo), isTrue);
    expect(_enabled(tester, _redo), isFalse);
    await tester.tap(_button(_undo));
    await tester.pump();
    expect(_text(editor), 'Original abc');
    await tester.tap(_button(_undo));
    await tester.pump();
    expect(_text(editor), _initialText);
    expect(_enabled(tester, _undo), isFalse);
    expect(_enabled(tester, _redo), isTrue);

    await tester.tap(_button(_redo));
    await tester.pump();
    expect(_text(editor), 'Original abc');
    expect(_enabled(tester, _undo), isTrue);
    expect(_enabled(tester, _redo), isTrue);
    await tester.tap(_button(_redo));
    await tester.pump();
    expect(_text(editor), 'Original abc!');
    expect(_enabled(tester, _redo), isFalse);

    await tester.tap(_button(_undo));
    await tester.pump();
    await tester.tap(_button(_undo));
    await tester.pump();
    await _insert(editor, ' new');
    await tester.pump();
    expect(_enabled(tester, _redo), isFalse);
    await tester.tap(find.bySemanticsLabel('Done'));
    await tester.pump();
    expect(_button(_undo), findsNothing);
    expect(_button(_redo), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('read-only notes hide both buttons', (tester) async {
    await _open(tester, readOnly: true);
    await tester.tap(find.text(_initialText, findRichText: true));
    await tester.pumpAndSettle();
    expect(_button(_undo), findsNothing);
    expect(_button(_redo), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Ctrl+Z, Ctrl+Shift+Z and Ctrl+Y replay editor history', (tester) async {
    final editor = await _open(tester);
    await _edit(tester, editor);
    await _insert(editor, '!');
    await tester.pump();

    await _chord(tester, LogicalKeyboardKey.keyZ);
    expect(_text(editor), _initialText);
    await _chord(tester, LogicalKeyboardKey.keyZ, shift: true);
    expect(_text(editor), 'Original!');
    await _chord(tester, LogicalKeyboardKey.keyZ);
    expect(_text(editor), _initialText);
    await _chord(tester, LogicalKeyboardKey.keyY);
    expect(_text(editor), 'Original!');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Ctrl+Z undoes text while the Android IME is composing', (tester) async {
    final editor = await _open(tester);
    await _edit(tester, editor);
    // The editor adds one leading space to its platform input buffer.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: ' Originalz',
        selection: TextSelection.collapsed(offset: 10),
        composing: TextRange(start: 9, end: 10),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();
    expect(_text(editor), 'Originalz');
    expect(editor.undoManager.undoStack.length, 1);

    await _chord(tester, LogicalKeyboardKey.keyZ);
    expect(_text(editor), _initialText);
    expect(tester.testTextInput.editingState?['composingBase'], -1);
    await _chord(tester, LogicalKeyboardKey.keyZ, shift: true);
    expect(_text(editor), 'Originalz');
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
