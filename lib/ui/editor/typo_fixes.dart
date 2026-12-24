import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../../l10n/strings.dart';
import '../../typo/typo_checker.dart';
import 'editor_commands.dart' show monostyledKey;
import 'span_parts.dart';

/// Phone keyboards already correct words while typing, so the app only does
/// it where a hardware keyboard sends plain letters: a desktop browser.
bool get typoFixesSupported =>
    kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.macOS || TargetPlatform.windows || TargetPlatform.linux => true,
      _ => false,
    };

/// Words the user changed back. They stay as typed until the app restarts.
final _keptWords = <String>{};

@visibleForTesting
void forgetKeptWords() => _keptWords.clear();

/// Fixes real words typed in place of other words, a couple of words after
/// they were typed. Only text typed letter by letter since the caret last
/// moved is ever checked.
class TypoFixes {
  TypoFixes(this.editor, {required this.load}) {
    _changes = editor.transactionStream.listen(_onTransaction);
  }

  final EditorState editor;
  final Future<TypoChecker> Function() load;

  /// Off keeps the marks of earlier fixes but makes no new ones.
  bool enabled = true;

  late final StreamSubscription<EditorTransactionValue> _changes;
  Future<TypoChecker?>? _checker;
  _TypedRun? _typing;
  _TypedRun? _finished;
  final _marks = <_Mark>[];
  bool _applying = false;

  /// Lets the frame of a key press finish before a check starts.
  static const _checkDelay = Duration(milliseconds: 40);
  static const _slice = Duration(milliseconds: 4);
  static const _markTime = Duration(seconds: 20);
  static final _word = RegExp(r"[A-Za-z]+(?:['’][A-Za-z]+)*");
  static final _wordEnd = RegExp(r"[A-Za-z'’]$");
  static final _wordStart = RegExp(r'^[A-Za-z]');
  static const _proseBlocks = {
    ParagraphBlockKeys.type,
    HeadingBlockKeys.type,
    TodoListBlockKeys.type,
    BulletedListBlockKeys.type,
    NumberedListBlockKeys.type,
    QuoteBlockKeys.type,
  };

  void dispose() {
    _changes.cancel();
    _typing?.stop();
    _finished?.stop();
    for (final mark in _marks) {
      mark.dispose();
    }
    _marks.clear();
  }

  void _onTransaction(EditorTransactionValue event) {
    final (time, transaction, options) = event;
    if (time != TransactionTime.after || transaction.operations.isEmpty) return;
    final undoing = options.resolvedSource == TransactionSource.undo;
    for (final operation in transaction.operations.whereType<UpdateOperation>()) {
      _moveMarks(operation, undoing: undoing);
    }
    if (_applying) return;
    final typed = options.resolvedSource == TransactionSource.userEdit
        ? _typedText(transaction)
        : null;
    if (typed == null) {
      _leaveLine(transaction);
    } else {
      _type(typed);
    }
  }

  /// The letter this transaction typed, or the letters it erased, before the
  /// caret. Null for any other edit.
  _Keystroke? _typedText(Transaction transaction) {
    if (transaction.operations.length != 1) return null;
    final operation = transaction.operations.single;
    final before = transaction.beforeSelection;
    final after = transaction.afterSelection;
    if (operation is! UpdateOperation || before == null || after == null) return null;
    if (!before.isCollapsed || !after.isCollapsed) return null;
    if (!before.end.path.equals(operation.path) || !after.end.path.equals(operation.path)) {
      return null;
    }
    final node = editor.getNodeAtPath(operation.path);
    final delta = node?.delta;
    final old = operation.oldAttributes[blockComponentDelta];
    if (node == null || delta == null || old is! List) return null;
    final oldLength = old.fold(0, (sum, part) => sum + (part['insert'] as String).length);
    final from = before.end.offset;
    final to = after.end.offset;
    if (delta.length - oldLength != to - from || to > from + 1 || to == from) return null;
    return to > from
        ? (node: node, offset: from, letter: delta.slice(from, to).toPlainText(), erased: 0)
        : (node: node, offset: to, letter: null, erased: from - to);
  }

  static String? _textOf(Attributes attributes) {
    final delta = attributes[blockComponentDelta];
    return delta is List ? Delta.fromJson(delta).toPlainText() : null;
  }

  void _type(_Keystroke edit) {
    final finished = _finished;
    if (finished != null && identical(finished.node, edit.node)) finished.stop();
    var run = _typing;
    final continues =
        run != null && identical(run.node, edit.node) && run.end == edit.offset + edit.erased;
    if (!continues || edit.offset < run.start) {
      run?.stop();
      run = _typing = edit.letter == null ? null : _TypedRun(edit.node, edit.offset);
    }
    final letter = edit.letter;
    if (run == null) return;
    run.end = edit.offset + (letter?.length ?? 0);
    if (run.checked > run.end) run.checked = run.end;
    if (letter != null && !_wordEnd.hasMatch(letter)) _schedule(run);
  }

  /// Return ends the line, so its last words can be checked too. Any other
  /// edit, undo and redo included, ends every check.
  void _leaveLine(Transaction transaction) {
    final run = _typing;
    _typing = null;
    _finished?.stop();
    _finished = null;
    if (run == null) return;
    if (!_isReturn(transaction, run)) return run.stop();
    _finished = run..lineEnded = true;
    _schedule(run);
  }

  bool _isReturn(Transaction transaction, _TypedRun run) {
    final caret = transaction.afterSelection;
    return transaction.operations.any((operation) => operation is InsertOperation) &&
        run.node.delta?.length == run.end &&
        caret != null &&
        caret == Selection.collapsed(Position(path: run.node.path.next));
  }

  static bool _isProse(Node node) =>
      _proseBlocks.contains(node.type) && node.attributes[monostyledKey] != true;

  void _schedule(_TypedRun run) {
    if (!enabled || !_isProse(run.node)) return;
    run.timer ??= Timer(_checkDelay, () async {
      try {
        await _check(run);
      } finally {
        run.timer = null;
      }
    });
  }

  Future<TypoChecker?> _load() async {
    try {
      return await load();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'raynotes typo fixes',
          silent: true,
        ),
      );
      return null;
    }
  }

  Future<void> _check(_TypedRun run) async {
    final checker = await (_checker ??= _load());
    if (checker == null) return;
    final clock = Stopwatch()..start();
    Future<void> pause() async {
      if (clock.elapsed < _slice) return;
      await Future<void>.delayed(Duration.zero);
      clock.reset();
    }

    while (run.live && enabled) {
      final word = _nextWord(run);
      if (word == null) return;
      run.checked = word.end;
      if (_keptWords.contains(word.text.toLowerCase()) || _isCodeOrLink(run.node, word)) continue;
      final before = _lineBefore(run.node);
      final fix = await checker.check(
        '$before${run.node.delta!.toPlainText()}',
        before.length + word.start,
        before.length + word.end,
        pause: pause,
      );
      if (fix == null) continue;
      await _inputDone();
      if (_canReplace(run, word)) await _replace(run, word, fix.replacement);
    }
  }

  /// The next typed word with two finished words after it, or any word left on
  /// a line that ended.
  _Word? _nextWord(_TypedRun run) {
    final delta = run.node.delta;
    if (delta == null || delta.length < run.end) return null;
    final text = delta.toPlainText().substring(0, run.end);
    final words = _word.allMatches(text, run.checked).iterator;
    if (!words.moveNext()) return null;
    var first = words.current;
    // The front of this word was already there.
    if (first.start == run.start &&
        run.start > 0 &&
        _wordEnd.hasMatch(text.substring(0, run.start))) {
      if (!words.moveNext()) return null;
      first = words.current;
    }
    var finishedAfter = 0;
    while (finishedAfter < 2 && words.moveNext() && words.current.end < run.end) {
      finishedAfter++;
    }
    if (finishedAfter < 2 && !run.lineEnded) return null;
    return (start: first.start, end: first.end, text: first[0]!);
  }

  bool _isCodeOrLink(Node node, _Word word) => node.delta!
      .slice(word.start, word.end)
      .any(
        (part) =>
            part.attributes?[AppFlowyRichTextKeys.code] == true ||
            part.attributes?[AppFlowyRichTextKeys.href] != null,
      );

  static String _lineBefore(Node node) {
    final text = node.previous?.delta?.toPlainText() ?? '';
    if (text.isEmpty || node.previous!.attributes[monostyledKey] == true) return '';
    return '${text.substring(text.length > 200 ? text.length - 200 : 0)}\n';
  }

  bool get _hasPendingInput => editor.service.keyboardService?.hasPendingInput == true;

  /// A key press carries the caret offset from before it reached the document.
  /// A fix in between would leave the caret in the wrong place.
  Future<void> _inputDone() async {
    for (var tries = 0; tries < 20 && _hasPendingInput; tries++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// The user may have typed, moved or composed while the check ran.
  bool _canReplace(_TypedRun run, _Word word) {
    if (!enabled || !run.live || editor.isDisposed || !editor.editable) return false;
    if (word.end > run.end || !editor.document.isNodeAttached(run.node)) return false;
    if (run.node.delta!.slice(word.start, word.end).toPlainText() != word.text) return false;
    if (!_isProse(run.node) || _isCodeOrLink(run.node, word)) return false;
    // Setting the selection takes the keyboard back from Find or a dialog.
    if (editor.service.keyboardService?.hasFocus == false) return false;
    final caret = editor.selection;
    if (caret == null || !caret.isCollapsed) return false;
    if (caret.end.path.equals(run.node.path) && caret.end.offset < word.end) return false;
    // A style picked for the next letter is lost when the selection is set.
    if (editor.toggledStyle.isNotEmpty) return false;
    return !_hasPendingInput;
  }

  Future<void> _replace(_TypedRun run, _Word word, String text) async {
    final mark = _Mark(
      run.node,
      word.start,
      original: word.text,
      replacement: text,
      onTap: _revert,
    );
    run
      ..checked += text.length - word.text.length
      ..end += text.length - word.text.length;
    await _swap(run.node, word.start, word.text, text);
    _marks.add(mark);
    mark.timer = Timer(_markTime, () => _hide(mark));
    run.node.notify();
  }

  void _revert(_Mark mark) {
    final node = mark.node;
    if (editor.isDisposed || !editor.editable || !editor.document.isNodeAttached(node)) return;
    _marks.remove(mark);
    _keptWords.add(mark.original.toLowerCase());
    _typing?.stop();
    _typing = null;
    unawaited(_swap(node, mark.start, mark.replacement, mark.original));
    node.notify();
    // The tap is still being handled by the mark's recognizer.
    scheduleMicrotask(mark.dispose);
  }

  /// Replaces one word as its own undo step and leaves the caret in place.
  Future<void> _swap(Node node, int start, String from, String to) async {
    final path = node.path;
    final end = start + from.length;
    Position keep(Position at) {
      if (!at.path.equals(path) || at.offset <= start) return at;
      if (at.offset >= end) return at.copyWith(offset: at.offset + to.length - from.length);
      return at.copyWith(offset: at.offset.clamp(start, start + to.length));
    }

    final caret = editor.selection;
    final history = editor.undoManager.undoStack;
    if (history.isNonEmpty) history.last.seal();
    final style = node.delta!.slice(start, end).first.attributes;
    _applying = true;
    try {
      await editor.apply(
        editor.transaction
          ..replaceText(node, start, from.length, to, attributes: {...?style})
          ..afterSelection = caret == null
              ? null
              : Selection(start: keep(caret.start), end: keep(caret.end)),
        skipHistoryDebounce: true,
      );
    } finally {
      _applying = false;
    }
  }

  /// Follows each fixed word through edits around it. A fixed word that an
  /// undo put back is left alone from then on.
  void _moveMarks(UpdateOperation operation, {required bool undoing}) {
    final node = editor.getNodeAtPath(operation.path);
    final marks = _marks.where((mark) => identical(mark.node, node)).toList();
    if (marks.isEmpty) return;
    final text = node!.delta?.toPlainText() ?? '';
    final old = _textOf(operation.oldAttributes);
    if (old == null || old == text) return;
    for (final mark in marks) {
      if (mark.follow(old, text) && mark.standsAlone(text)) continue;
      if (undoing && text.startsWith(mark.original, mark.start)) {
        _keptWords.add(mark.original.toLowerCase());
      }
      _marks.remove(mark);
      mark.dispose();
    }
  }

  void _hide(_Mark mark) {
    mark.visible = false;
    if (editor.document.isNodeAttached(mark.node)) mark.node.notify();
  }

  bool hasMarks(Node node) => _marks.any((mark) => mark.visible && identical(mark.node, node));

  /// Underlines the fixed words in the text run at [offset]. A tap changes a
  /// word back.
  InlineSpan decorate(BuildContext context, Node node, int offset, TextSpan span) {
    final marks = [
      for (final mark in _marks)
        if (mark.visible && identical(mark.node, node)) mark,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final strings = context.l10n;
    final color = CupertinoColors.systemBlue.resolveFrom(context);
    return splitSpan(span, offset, [
      for (final mark in marks)
        (
          start: mark.start,
          end: mark.start + mark.replacement.length,
          build: (text) => TextSpan(
            text: text,
            semanticsLabel: strings.wordCorrected(mark.replacement, mark.original),
            recognizer: mark.recognizer,
            mouseCursor: SystemMouseCursors.click,
            style: TextStyle(
              decoration: TextDecoration.underline,
              decorationColor: color,
              decorationThickness: 2,
            ),
          ),
        ),
    ]);
  }
}

typedef _Word = ({int start, int end, String text});
typedef _Keystroke = ({Node node, int offset, String? letter, int erased});

/// Text typed without a break, from [start] to [end] in [node].
class _TypedRun {
  _TypedRun(this.node, this.start) : end = start, checked = start;

  final Node node;
  final int start;
  int end;

  /// Words before this offset are done.
  int checked;
  bool lineEnded = false;
  bool live = true;
  Timer? timer;

  void stop() {
    live = false;
    timer?.cancel();
  }
}

class _Mark {
  _Mark(
    this.node,
    this.start, {
    required this.original,
    required this.replacement,
    required void Function(_Mark) onTap,
  }) {
    recognizer = TapGestureRecognizer()..onTap = () => onTap(this);
  }

  final Node node;
  final String original;
  final String replacement;
  late final TapGestureRecognizer recognizer;
  int start;
  bool visible = true;
  Timer? timer;

  /// Moves with the edit from [old] to [text]. False when it changed the word.
  bool follow(String old, String text) {
    final shorter = old.length < text.length ? old.length : text.length;
    var from = 0;
    while (from < shorter && old.codeUnitAt(from) == text.codeUnitAt(from)) {
      from++;
    }
    var tail = 0;
    while (tail < shorter - from &&
        old.codeUnitAt(old.length - 1 - tail) == text.codeUnitAt(text.length - 1 - tail)) {
      tail++;
    }
    if (from >= start + replacement.length) return true;
    if (old.length - tail > start) return false;
    start += text.length - old.length;
    return true;
  }

  /// False when letters were typed onto the word, as in "froms".
  bool standsAlone(String text) =>
      !TypoFixes._wordEnd.hasMatch(text.substring(0, start)) &&
      !TypoFixes._wordStart.hasMatch(text.substring(start + replacement.length));

  void dispose() {
    timer?.cancel();
    recognizer.dispose();
  }
}
