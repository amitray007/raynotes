import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../widgets/action_menu.dart';
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import 'editor_surface.dart';

/// One hit of Find in Note: [length] characters at [start] of [node].
typedef FindMatch = ({Node node, int start, int length});

final _wordCharacter = RegExp(r'[\p{L}\p{M}\p{N}\p{Pc}]', unicode: true);

/// Visits literal matches in document order, retaining Dart's UTF-16 offsets.
List<FindMatch> findMatches(
  Document document,
  String query, {
  bool matchCase = false,
  bool wholeWords = false,
}) {
  if (query.isEmpty) return const [];
  final pattern = RegExp(RegExp.escape(query), caseSensitive: matchCase, unicode: true);
  final found = <FindMatch>[];
  void visit(Node node) {
    final text = node.delta?.toPlainText();
    if (text != null) {
      for (final match in pattern.allMatches(text)) {
        if (wholeWords && !_atWordEdges(text, match.start, match.end)) continue;
        found.add((node: node, start: match.start, length: match.end - match.start));
      }
    }
    node.children.forEach(visit);
  }

  document.root.children.forEach(visit);
  return found;
}

bool _atWordEdges(String text, int start, int end) {
  if (end < text.length && _wordCharacter.matchAsPrefix(text, end) != null) return false;
  if (start == 0) return true;
  final previous = text.codeUnitAt(start - 1);
  final isLowSurrogate = previous >= 0xdc00 && previous <= 0xdfff;
  final offset = isLowSurrogate && start > 1 ? start - 2 : start - 1;
  return _wordCharacter.matchAsPrefix(text, offset) == null;
}

enum _FindOption { matchCase, wholeWords, replace }

/// One transaction that swaps [hits] for [text]. Each hit keeps the formatting
/// at its start; text outside the hits is untouched. Later hits of a node go
/// first so earlier offsets stay valid.
Transaction replaceMatches(EditorState editor, List<FindMatch> hits, String text) {
  final transaction = editor.transaction;
  for (final hit in hits.reversed) {
    transaction.replaceText(hit.node, hit.start, hit.length, text);
  }
  transaction.afterSelection = editor.selection;
  return transaction;
}

/// The state of a Find in Note session: the matches and the current one.
class FindController extends ChangeNotifier {
  FindController(this.editor, {this.scroll});

  final EditorState editor;
  final EditorScrollController? scroll;
  String query = '';
  List<FindMatch> matches = const [];
  int current = 0;
  bool matchCase = false;
  bool wholeWords = false;
  bool _closed = false;
  bool _replacing = false;
  Timer? _refreshTimer;
  final _matchesByNode = Map<Node, List<FindMatch>>.identity();

  bool hasMatches(Node node) => _matchesByNode.containsKey(node);

  void setOptions({bool? matchCase, bool? wholeWords}) {
    this.matchCase = matchCase ?? this.matchCase;
    this.wholeWords = wholeWords ?? this.wholeWords;
    _search();
  }

  String get count => matchCount(englishStrings);

  String matchCount(AppLocalizations strings) => matches.isEmpty
      ? (query.isEmpty ? '' : strings.noResults)
      : strings.matchPosition(current + 1, matches.length);

  void setQuery(String value) {
    query = value;
    _search();
  }

  /// Searches again, for text that changed under the bar.
  void refresh() {
    if (_closed || query.isEmpty || _replacing) return;
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 120), _flushRefresh);
  }

  void _flushRefresh() {
    if (_refreshTimer != null || !_matchesByNode.keys.every(editor.document.isNodeAttached)) {
      _search(keepCurrent: true);
    }
  }

  void step(int delta) {
    _flushRefresh();
    if (matches.isEmpty) return;
    final previous = matches[current].node;
    current = (current + delta) % matches.length;
    final next = matches[current].node;
    _notifyMatchNode(previous);
    if (!identical(previous, next)) _notifyMatchNode(next);
    notifyListeners();
    _reveal();
  }

  /// Swaps the current match and advances past the replacement text.
  Future<void> replaceCurrent(String text) async {
    _flushRefresh();
    if (matches.isEmpty || _replacing) return;
    final hit = matches[current];
    final next = Position(path: hit.node.path, offset: hit.start + text.length);
    _replacing = true;
    try {
      await editor.apply(replaceMatches(editor, [hit], text));
      _search(next: next);
    } finally {
      _replacing = false;
    }
  }

  Future<void> replaceAll(String text) async {
    _flushRefresh();
    if (matches.isEmpty || _replacing) return;
    _replacing = true;
    try {
      await editor.apply(replaceMatches(editor, matches, text));
      _search();
    } finally {
      _replacing = false;
    }
  }

  void close() {
    if (_closed) return;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _closed = true;
    final old = matches;
    matches = const [];
    _matchesByNode.clear();
    _redraw(old);
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }

  void _search({bool keepCurrent = false, Position? next}) {
    if (_closed) return;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    final old = matches;
    matches = editor.isDisposed
        ? const []
        : findMatches(editor.document, query, matchCase: matchCase, wholeWords: wholeWords);
    current = keepCurrent && current < matches.length ? current : 0;
    if (next != null) {
      final index = matches.indexWhere(
        (hit) =>
            hit.node.path > next.path ||
            (hit.node.path.equals(next.path) && hit.start >= next.offset),
      );
      if (index != -1) current = index;
    }
    _matchesByNode.clear();
    for (final match in matches) {
      (_matchesByNode[match.node] ??= []).add(match);
    }
    _redraw([...old, ...matches]);
    notifyListeners();
    _reveal();
  }

  /// Blocks draw their text only when they change, so each one is nudged.
  void _redraw(List<FindMatch> hits) {
    for (final node in hits.map((m) => m.node).toSet()) {
      _notifyMatchNode(node);
    }
  }

  void _notifyMatchNode(Node node) {
    if (editor.document.isNodeAttached(node)) node.notify();
  }

  void _reveal() {
    if (matches.isEmpty) return;
    final node = matches[current].node;
    final context = node.key.currentContext;
    if (context == null) {
      final list = scroll?.itemScrollController;
      if (list?.isAttached == true && node.path.isNotEmpty) {
        list!.scrollTo(
          index: node.path.first + (editor.showHeader ? 1 : 0),
          alignment: 0.3,
          duration: const Duration(milliseconds: 200),
        );
      }
      return;
    }
    Scrollable.ensureVisible(context, alignment: 0.3, duration: const Duration(milliseconds: 200));
  }

  /// Splits [span] so the hits in the run at [offset] get a background.
  InlineSpan highlight(Node node, int offset, TextSpan span, Color all, Color active) {
    final text = span.text;
    final nodeMatches = _matchesByNode[node];
    if (text == null || nodeMatches == null) return span;
    final end = offset + text.length;
    final parts = <TextSpan>[];
    var at = 0;
    for (final hit in nodeMatches) {
      if (hit.start >= end) break;
      if (hit.start + hit.length <= offset) continue;
      final from = (hit.start - offset).clamp(0, text.length);
      final to = (hit.start + hit.length - offset).clamp(0, text.length);
      if (from > at) parts.add(TextSpan(text: text.substring(at, from)));
      parts.add(
        TextSpan(
          text: text.substring(from, to),
          style: TextStyle(backgroundColor: hit == matches[current] ? active : all),
        ),
      );
      at = to;
    }
    if (parts.isEmpty) return span;
    if (at < text.length) parts.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: span.style, recognizer: span.recognizer, children: parts);
  }
}

/// The close button, search field and match controls above the keyboard.
class FindBar extends StatefulWidget {
  const FindBar({super.key, required this.controller, required this.onDone, this.readOnly = false});

  final FindController controller;
  final VoidCallback onDone;

  /// A Read Only note can be searched but not changed, so Replace is hidden.
  final bool readOnly;

  @override
  State<FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<FindBar> {
  final _field = TextEditingController();
  final _replacement = TextEditingController();
  bool _replacing = false;

  @override
  void dispose() {
    _field.dispose();
    _replacement.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: NotesMetrics.barHeight,
            child: Row(
              children: [
                EditorSurface(
                  child: BarIcon(
                    icon: NotesIcons.close,
                    label: context.l10n.closeFind,
                    onPressed: widget.onDone,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: EditorSurface(
                    padding: const EdgeInsets.only(right: 10),
                    child: _findRow(colors, controller),
                  ),
                ),
                const SizedBox(width: 6),
                EditorSurface(
                  child: Row(
                    children: [
                      BarIcon(
                        icon: CupertinoIcons.chevron_up,
                        label: context.l10n.previousMatch,
                        onPressed: controller.matches.isEmpty ? null : () => controller.step(-1),
                      ),
                      BarIcon(
                        icon: CupertinoIcons.chevron_down,
                        label: context.l10n.nextMatch,
                        onPressed: controller.matches.isEmpty ? null : () => controller.step(1),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_replacing && !widget.readOnly) ...[
            const SizedBox(height: 6),
            EditorSurface(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: SizedBox(
                height: NotesMetrics.barHeight,
                child: _replaceRow(colors, controller),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _findRow(NotesColors colors, FindController controller) => Row(
    children: [
      ActionMenu<_FindOption>(
        border: editorOverlayBorder(context),
        surfaceColor: editorOverlayColor(context),
        actions: [
          MenuAction(_FindOption.matchCase, context.l10n.matchCase, checked: controller.matchCase),
          MenuAction(
            _FindOption.wholeWords,
            context.l10n.wholeWords,
            checked: controller.wholeWords,
          ),
          if (!widget.readOnly)
            MenuAction(
              _FindOption.replace,
              _replacing ? context.l10n.hideReplace : context.l10n.replace,
              dividerBefore: true,
            ),
        ],
        onSelected: (option) => switch (option) {
          _FindOption.matchCase => controller.setOptions(matchCase: !controller.matchCase),
          _FindOption.wholeWords => controller.setOptions(wholeWords: !controller.wholeWords),
          _FindOption.replace => setState(() => _replacing = !_replacing),
        },
        builder: (context, open) =>
            BarIcon(icon: CupertinoIcons.search, label: context.l10n.findOptions, onPressed: open),
      ),
      Expanded(
        flex: 2,
        child: CupertinoTextField.borderless(
          controller: _field,
          autofocus: true,
          padding: EdgeInsets.zero,
          placeholder: context.l10n.findInNote,
          style: NotesText.body.copyWith(color: colors.label),
          placeholderStyle: NotesText.body.copyWith(color: colors.tertiaryLabel),
          cursorColor: colors.accent,
          textInputAction: TextInputAction.search,
          onChanged: controller.setQuery,
          onTapOutside: (_) {},
          onSubmitted: (_) => controller.step(1),
        ),
      ),
      Flexible(
        child: Text(
          controller.matchCount(context.l10n),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
        ),
      ),
    ],
  );

  Widget _replaceRow(NotesColors colors, FindController controller) {
    final enabled = controller.matches.isNotEmpty;
    return Row(
      children: [
        Icon(CupertinoIcons.arrow_right_arrow_left, size: 18, color: colors.secondaryLabel),
        const SizedBox(width: 8),
        Expanded(
          child: CupertinoTextField.borderless(
            controller: _replacement,
            padding: EdgeInsets.zero,
            placeholder: context.l10n.replaceWith,
            style: NotesText.body.copyWith(color: colors.label),
            placeholderStyle: NotesText.body.copyWith(color: colors.tertiaryLabel),
            cursorColor: colors.accent,
            onTapOutside: (_) {},
            onSubmitted: (_) => controller.replaceCurrent(_replacement.text),
          ),
        ),
        _TextAction(
          label: context.l10n.replace,
          onPressed: enabled ? () => controller.replaceCurrent(_replacement.text) : null,
        ),
        _TextAction(
          label: context.l10n.all,
          semanticLabel: context.l10n.replaceAll,
          onPressed: enabled ? () => controller.replaceAll(_replacement.text) : null,
        ),
      ],
    );
  }
}

/// A plain accent-colored text button inside the glass bar.
class _TextAction extends StatelessWidget {
  const _TextAction({required this.label, required this.onPressed, this.semanticLabel});

  final String? semanticLabel;

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Semantics(
      button: true,
      label: semanticLabel ?? label,
      child: PressScale(
        onPressed: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Text(
            label,
            style: NotesText.body.copyWith(
              color: onPressed == null ? colors.tertiaryLabel : colors.accent,
            ),
          ),
        ),
      ),
    );
  }
}
