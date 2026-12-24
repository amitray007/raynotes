import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/l10n/strings.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/typo/typo_checker.dart';
import 'package:raynotes/ui/editor/editor_commands.dart' show monostyledKey;
import 'package:raynotes/ui/editor/typo_fixes.dart';

import '../support/typo_checker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final checker = readTypoChecker();
  setUp(forgetKeptWords);

  /// A note with the caret at the end of its last block.
  (EditorState, TypoFixes) open(List<Node> blocks, {Future<TypoChecker> Function()? load}) {
    final editor = EditorState(
      document: Document.blank()..insert([0], blocks),
      minHistoryItemDuration: const Duration(milliseconds: 500),
    );
    final typos = TypoFixes(editor, load: load ?? () async => checker);
    addTearDown(() {
      typos.dispose();
      editor.dispose();
    });
    final last = blocks.length - 1;
    editor.selection = Selection.collapsed(
      Position(path: [last], offset: blocks[last].delta!.length),
    );
    return (editor, typos);
  }

  Future<void> type(EditorState editor, String text, {Attributes? style}) async {
    for (final letter in text.split('')) {
      final caret = editor.selection!.end;
      final node = editor.getNodeAtPath(caret.path)!;
      await editor.apply(
        editor.transaction..insertText(node, caret.offset, letter, attributes: style),
      );
    }
  }

  String line(EditorState editor, [int index = 0]) =>
      editor.getNodeAtPath([index])!.delta!.toPlainText();

  Future<void> until(String Function() read, String expected) async {
    final clock = Stopwatch()..start();
    while (read() != expected && clock.elapsed < const Duration(seconds: 5)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(read(), expected);
  }

  /// Types a mistake that must be fixed, so a word before it was surely read.
  Future<void> expectUntouched(EditorState editor, String kept) async {
    await editor.insertNewLine();
    final next = editor.selection!.end.path.single;
    await type(editor, 'yeah, its always like that ');
    await until(() => line(editor, next), "yeah, it's always like that ");
    expect(line(editor, next - 1), kept);
  }

  test('fixes a word once two more are typed and keeps the caret with the text', () async {
    final (editor, _) = open([paragraphNode(text: '')]);
    await type(editor, 'I think your right about');
    expect(line(editor), 'I think your right about');
    await type(editor, ' ');
    await until(() => line(editor), "I think you're right about ");
    expect(editor.selection, Selection.collapsed(Position(path: [0], offset: 27)));
    await type(editor, 'that');
    expect(line(editor), "I think you're right about that");
  });

  test('typing goes on while a check runs', () async {
    final (editor, _) = open([paragraphNode(text: '')]);
    await type(editor, 'I got a letter form the bank ');
    for (final letter in 'about my card'.split('')) {
      await type(editor, letter);
      await Future<void>.delayed(const Duration(milliseconds: 7));
    }
    await until(() => line(editor), 'I got a letter from the bank about my card');
    expect(editor.selection!.end.offset, line(editor).length);
  });

  test('one undo reverts the fix, keeps the typing, and leaves the word alone', () async {
    final (editor, _) = open([paragraphNode(text: '')]);
    await type(editor, 'I got a letter form the bank ');
    await until(() => line(editor), 'I got a letter from the bank ');
    editor.undoManager.undo();
    expect(line(editor), 'I got a letter form the bank ');
    expect(editor.selection!.end.offset, 29);
    await type(editor, 'and one form the shop ');
    await expectUntouched(editor, 'I got a letter form the bank and one form the shop ');
  });

  test('redo brings the fix back', () async {
    final (editor, _) = open([paragraphNode(text: '')]);
    await type(editor, 'I got a letter form the bank ');
    await until(() => line(editor), 'I got a letter from the bank ');
    editor.undoManager
      ..undo()
      ..redo();
    expect(line(editor), 'I got a letter from the bank ');
  });

  test('Return checks the last words of the line', () async {
    final (editor, _) = open([paragraphNode(text: '')]);
    await type(editor, 'I know it seems easy but its not');
    await editor.insertNewLine();
    await until(() => line(editor), "I know it seems easy but it's not");
    expect(editor.selection, Selection.collapsed(Position(path: [1], offset: 0)));
  });

  test('text that was there, pasted or half typed is never changed', () async {
    const old = 'I got a letter form the bank today';
    final (editor, _) = open([paragraphNode(text: old)]);
    await type(editor, ' and then I left ');
    await expectUntouched(editor, '$old and then I left ');

    final (pasted, _) = open([paragraphNode(text: '')]);
    await pasted.apply(
      pasted.transaction..insertText(pasted.getNodeAtPath([0])!, 0, 'I got a letter form the '),
    );
    await type(pasted, 'bank today ');
    await expectUntouched(pasted, 'I got a letter form the bank today ');

    final (half, _) = open([paragraphNode(text: 'I got a letter fo')]);
    await type(half, 'rm the bank ');
    await expectUntouched(half, 'I got a letter form the bank ');
  });

  test('opening a note or moving the caret makes no edit', () async {
    var loads = 0;
    final (editor, _) = open(
      [paragraphNode(text: 'I got a letter form the bank today')],
      load: () async {
        loads++;
        return checker;
      },
    );
    var edits = 0;
    final changes = editor.transactionStream.listen((_) => edits++);
    addTearDown(changes.cancel);
    editor.selection = Selection.collapsed(Position(path: [0], offset: 5));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect((edits, loads), (0, 0));
    expect(editor.undoManager.undoStack.isEmpty, isTrue);
  });

  test('code, links and Monostyled lines are left alone', () async {
    for (final style in [
      {AppFlowyRichTextKeys.code: true},
      {AppFlowyRichTextKeys.href: 'https://example.com'},
    ]) {
      final (editor, _) = open([paragraphNode(text: '')]);
      await type(editor, 'I got a letter form the bank ', style: style);
      await expectUntouched(editor, 'I got a letter form the bank ');
    }

    final (mono, _) = open([
      paragraphNode(delta: Delta(), attributes: {monostyledKey: true}),
    ]);
    await type(mono, 'I got a letter form the bank ');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(line(mono), 'I got a letter form the bank ');
  });

  test('a fixed word keeps its style', () async {
    final bold = {AppFlowyRichTextKeys.bold: true};
    final (editor, _) = open([paragraphNode(text: '')]);
    await type(editor, 'I got a letter form the bank ', style: bold);
    await until(() => line(editor), 'I got a letter from the bank ');
    expect(editor.getNodeAtPath([0])!.delta!.single.attributes, bold);
  });

  test('a selection made during the check stops the fix', () async {
    final ready = Completer<TypoChecker>();
    final (editor, _) = open([paragraphNode(text: '')], load: () => ready.future);
    await type(editor, 'I got a letter form the bank ');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    editor.selection = Selection.single(path: [0], startOffset: 0, endOffset: 12);
    ready.complete(checker);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(line(editor), 'I got a letter form the bank ');
  });

  /// Types a line whose check waits for [ready], so edits can come first.
  Future<(EditorState, Completer<TypoChecker>)> typeBeforeLoad(String text) async {
    final ready = Completer<TypoChecker>();
    final (editor, _) = open([paragraphNode(text: '')], load: () => ready.future);
    await type(editor, text);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    return (editor, ready);
  }

  test('an undo on the next line stops a waiting check and keeps redo', () async {
    final (editor, ready) = await typeBeforeLoad('I got a letter form the bank ');
    await editor.insertNewLine();
    editor.undoManager.undoStack.last.seal();
    await type(editor, 'x');
    editor.undoManager.undo();
    ready.complete(checker);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(line(editor), 'I got a letter form the bank ');
    editor.undoManager.redo();
    expect(line(editor, 1), 'x');
  });

  test('a line made Monostyled during the check is left alone', () async {
    final (editor, ready) = await typeBeforeLoad('I got a letter form the bank ');
    editor.getNodeAtPath([0])!.updateAttributes({monostyledKey: true});
    ready.complete(checker);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(line(editor), 'I got a letter form the bank ');
  });

  test('a block inserted below does not count as Return', () async {
    final (editor, _) = open([paragraphNode(text: '')]);
    await type(editor, 'I know it seems easy but its not');
    await editor.apply(
      editor.transaction
        ..insertNode([1], paragraphNode(text: 'a photo'))
        ..afterSelection = editor.selection,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(line(editor), 'I know it seems easy but its not');
  });

  test('turned off, it neither loads nor changes anything', () async {
    var loads = 0;
    final (editor, typos) = open(
      [paragraphNode(text: '')],
      load: () async {
        loads++;
        return checker;
      },
    );
    typos.enabled = false;
    await type(editor, 'I got a letter form the bank ');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect((line(editor), loads), ('I got a letter form the bank ', 0));
  });

  test('a failed load leaves typing alone', () async {
    final reported = <FlutterErrorDetails>[];
    final handler = FlutterError.onError;
    FlutterError.onError = reported.add;
    addTearDown(() => FlutterError.onError = handler);
    final (editor, _) = open([paragraphNode(text: '')], load: () => throw StateError('offline'));
    await type(editor, 'I got a letter form the bank ');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    FlutterError.onError = handler;
    expect(line(editor), 'I got a letter form the bank ');
    expect(reported, hasLength(1));
    expect(reported.single.toString(), isNot(contains('letter')));
  });

  testWidgets('a fixed word is underlined and one tap changes it back', (tester) async {
    late EditorState editor;
    late TypoFixes typos;
    await tester.runAsync(() async {
      (editor, typos) = open([paragraphNode(text: '')]);
      await type(editor, 'I think your right about ');
      await until(() => line(editor), "I think you're right about ");
      await type(editor, 'that ');
    });
    final node = editor.getNodeAtPath([0])!;
    late InlineSpan drawn;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: notesTheme(Brightness.light),
        home: Builder(
          builder: (context) {
            drawn = typos.decorate(context, node, 0, TextSpan(text: line(editor)));
            return Text.rich(drawn);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    TextSpan? marked;
    drawn.visitChildren((span) {
      if (span is TextSpan && span.recognizer != null) marked = span;
      return true;
    });
    expect(marked?.text, "you're");
    expect(marked?.style?.decoration, TextDecoration.underline);
    expect(marked?.semanticsLabel, "you're, corrected from your. Tap to change back.");

    // Inside the longer fixed word, past the end of the word it goes back to.
    editor.selection = Selection.collapsed(Position(path: [0], offset: 13));
    (marked!.recognizer! as TapGestureRecognizer).onTap!();
    expect(line(editor), 'I think your right about that ');
    expect(editor.selection!.end.offset, 12);
    editor.undoManager.undo();
    expect(line(editor), "I think you're right about that ");
    typos.dispose();
  });
}
