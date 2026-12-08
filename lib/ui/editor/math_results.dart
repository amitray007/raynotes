import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';

final _spaces = RegExp(r'\s+');

/// Evaluate one arithmetic line ending in "=". The grammar accepts decimals,
/// parentheses, unary signs and the four arithmetic operators.
String? mathResult(String line) {
  if (line.length > 120 || !line.endsWith('=')) return null;
  final expression = line.substring(0, line.length - 1).replaceAll(_spaces, ' ').trim();
  try {
    final parser = _Arithmetic(expression);
    final value = parser.expression();
    if (!parser.finished || !value.isFinite) return null;
    if (value == 0) return '0';
    final rounded = double.parse(value.toStringAsPrecision(12));
    final text = rounded.toString();
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  } on FormatException {
    return null;
  }
}

class _Arithmetic {
  _Arithmetic(this.source);

  final String source;
  int _offset = 0;
  static final _decimal = RegExp(r'(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)');

  bool get finished {
    _skipSpaces();
    return _offset == source.length;
  }

  double expression() {
    var value = _product();
    while (true) {
      if (_take('+')) {
        value += _product();
      } else if (_take('-') || _take('−')) {
        value -= _product();
      } else {
        return value;
      }
    }
  }

  double _product() {
    var value = _operand();
    while (true) {
      if (_take('*') || _take('×')) {
        value *= _operand();
      } else if (_take('/') || _take('÷')) {
        value /= _operand();
      } else {
        return value;
      }
    }
  }

  double _operand() {
    if (_take('+')) return _operand();
    if (_take('-') || _take('−')) return -_operand();
    if (_take('(')) {
      final value = expression();
      if (!_take(')')) throw const FormatException('Missing closing parenthesis');
      return value;
    }
    final match = _decimal.matchAsPrefix(source, _offset);
    if (match == null) throw const FormatException('Expected a number');
    _offset = match.end;
    return double.parse(match[0]!);
  }

  bool _take(String token) {
    _skipSpaces();
    if (!source.startsWith(token, _offset)) return false;
    _offset++;
    return true;
  }

  void _skipSpaces() {
    while (_offset < source.length && source[_offset] == ' ') {
      _offset++;
    }
  }
}

typedef MathSuggestion = ({Node node, Position caret, String input, String result});

MathSuggestion? mathSuggestionAt(EditorState editor) {
  final selection = editor.selection;
  if (selection == null || !selection.isCollapsed) return null;
  final caret = selection.end;
  if (caret.offset < 2 || caret.offset > 120) return null;
  final node = editor.getNodeAtPath(caret.path);
  final delta = node?.delta;
  if (node == null || delta == null) return null;
  final last = delta.lastOrNull;
  if (last is! TextInsert) return null;
  if (!last.text.endsWith('=') || delta.length != caret.offset) return null;
  final input = delta.toPlainText();
  final result = mathResult(input);
  return result == null ? null : (node: node, caret: caret, input: input, result: result);
}

/// Insert on the typed "=" only. Cursor movement, paste, undo and redo
/// do not run this shortcut.
final insertMathResultEvent = CharacterShortcutEvent(
  key: 'insert math result',
  character: '=',
  handler: (editor) async {
    final selection = editor.selection;
    if (selection == null || !selection.isCollapsed) return false;
    final caret = selection.end;
    if (caret.offset == 0 || caret.offset >= 120) return false;
    final node = editor.getNodeAtPath(caret.path);
    final delta = node?.delta;
    if (node == null || delta == null || delta.length != caret.offset) return false;
    final result = mathResult('${delta.toPlainText()}=');
    if (result == null) return false;

    final afterEquals = caret.copyWith(offset: caret.offset + 1);
    await editor.apply(
      editor.transaction
        ..insertText(node, caret.offset, '=')
        ..afterSelection = Selection.collapsed(afterEquals),
      skipHistoryDebounce: true,
    );
    await _insertResult(editor, node, afterEquals, result);
    return true;
  },
);

Future<void> _insertResult(EditorState editor, Node node, Position caret, String result) {
  final history = editor.undoManager.undoStack;
  if (history.isNonEmpty) history.last.seal();
  final text = ' $result';
  return editor.apply(
    editor.transaction
      ..insertText(node, caret.offset, text)
      ..afterSelection = Selection.collapsed(caret.copyWith(offset: caret.offset + text.length)),
    skipHistoryDebounce: true,
  );
}

class MathSuggestionOverlay extends StatefulWidget {
  const MathSuggestionOverlay({
    super.key,
    required this.editor,
    required this.suggestion,
    required this.scrollOffset,
    required this.topInset,
    required this.bottomInset,
  });

  final EditorState editor;
  final MathSuggestion suggestion;
  final Listenable scrollOffset;
  final double topInset;
  final double bottomInset;

  @override
  State<MathSuggestionOverlay> createState() => _MathSuggestionOverlayState();
}

class _MathSuggestionOverlayState extends State<MathSuggestionOverlay> {
  Rect? _caret;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.scrollOffset.addListener(_position);
    _schedulePosition();
  }

  @override
  void didUpdateWidget(MathSuggestionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollOffset != widget.scrollOffset) {
      oldWidget.scrollOffset.removeListener(_position);
      widget.scrollOffset.addListener(_position);
    }
    _schedulePosition();
  }

  @override
  void dispose() {
    widget.scrollOffset.removeListener(_position);
    super.dispose();
  }

  void _schedulePosition() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _position();
    });
  }

  void _position() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final suggestion = widget.suggestion;
    final selectable = suggestion.node.selectable;
    final local = selectable?.getCursorRectInPosition(suggestion.caret, shiftWithBaseOffset: true);
    Rect? caret;
    if (local != null && selectable != null) {
      final global = selectable.transformRectToGlobal(local, shiftWithBaseOffset: true);
      final origin = box.globalToLocal(global.topLeft);
      if (origin.dy >= widget.topInset && origin.dy < box.size.height - widget.bottomInset) {
        caret = origin & global.size;
      }
    }
    if (caret != _caret) setState(() => _caret = caret);
  }

  void _accept() {
    final editor = widget.editor;
    final previous = widget.suggestion;
    if (mathSuggestionAt(editor) != previous) return;
    _insertResult(editor, previous.node, previous.caret, previous.result);
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final caret = _caret;
    final result = widget.suggestion.result;
    const maxChipWidth = 156.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (caret == null) return const SizedBox.expand();
        final inline = caret.right + maxChipWidth < constraints.maxWidth;
        return Stack(
          children: [
            Positioned(
              left: (inline ? caret.right + 7 : caret.left - 36).clamp(
                8.0,
                (constraints.maxWidth - maxChipWidth).clamp(8.0, constraints.maxWidth),
              ),
              top: inline ? caret.top - 8 : caret.bottom + 2,
              child: Semantics(
                button: true,
                label: context.l10n.insertMathResult(result),
                excludeSemantics: true,
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(44, 36),
                  color: colors.selection,
                  borderRadius: BorderRadius.circular(12),
                  onPressed: _accept,
                  child: Text(result, style: NotesText.subheadline.copyWith(color: colors.label)),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
