import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';

import '../../theme/tokens.dart';
import '../widgets/glass.dart';

/// One hit of Find in Note: [length] characters at [start] of [node].
typedef FindMatch = ({Node node, int start, int length});

/// Every case-insensitive hit of [query] in the text of [document], in
/// reading order.
List<FindMatch> findMatches(Document document, String query) {
  if (query.isEmpty) return const [];
  final needle = query.toLowerCase();
  final found = <FindMatch>[];
  void visit(Node node) {
    final text = node.delta?.toPlainText().toLowerCase();
    if (text != null) {
      for (var at = text.indexOf(needle); at >= 0; at = text.indexOf(needle, at + needle.length)) {
        found.add((node: node, start: at, length: needle.length));
      }
    }
    node.children.forEach(visit);
  }

  document.root.children.forEach(visit);
  return found;
}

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
  FindController(this.editor);

  final EditorState editor;
  String query = '';
  List<FindMatch> matches = const [];
  int current = 0;

  String get count =>
      matches.isEmpty ? (query.isEmpty ? '' : 'No results') : '${current + 1} of ${matches.length}';

  void setQuery(String value) {
    query = value;
    _search();
  }

  /// Searches again, for text that changed under the bar.
  void refresh() => _search(keepCurrent: true);

  void step(int delta) {
    if (matches.isEmpty) return;
    current = (current + delta) % matches.length;
    _redraw(matches);
    notifyListeners();
    _reveal();
  }

  /// Swaps the current match for [text] and moves on to the next one.
  Future<void> replaceCurrent(String text) async {
    if (matches.isEmpty) return;
    final ownHits = query.toLowerCase().allMatches(text.toLowerCase()).length;
    await editor.apply(replaceMatches(editor, [matches[current]], text));
    current += ownHits;
    _search(keepCurrent: true);
  }

  Future<void> replaceAll(String text) async {
    if (matches.isEmpty) return;
    await editor.apply(replaceMatches(editor, matches, text));
    _search();
  }

  void close() {
    query = '';
    _search();
  }

  void _search({bool keepCurrent = false}) {
    final old = matches;
    matches = findMatches(editor.document, query);
    current = keepCurrent && current < matches.length ? current : 0;
    _redraw([...old, ...matches]);
    notifyListeners();
    _reveal();
  }

  /// Blocks draw their text only when they change, so each one is nudged.
  void _redraw(List<FindMatch> hits) {
    for (final node in hits.map((m) => m.node).toSet()) {
      node.notify();
    }
  }

  void _reveal() {
    if (matches.isEmpty) return;
    final context = matches[current].node.key.currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(context, alignment: 0.3, duration: const Duration(milliseconds: 200));
  }

  /// Splits [span] so the hits in the run at [offset] get a background.
  InlineSpan highlight(Node node, int offset, TextSpan span, Color all, Color active) {
    final text = span.text;
    if (text == null || matches.isEmpty) return span;
    final end = offset + text.length;
    final hits = [
      for (var i = 0; i < matches.length; i++)
        if (matches[i].node == node &&
            matches[i].start < end &&
            matches[i].start + matches[i].length > offset)
          (matches[i], i == current),
    ];
    if (hits.isEmpty) return span;
    final parts = <TextSpan>[];
    var at = 0;
    for (final (hit, isCurrent) in hits) {
      final from = (hit.start - offset).clamp(0, text.length);
      final to = (hit.start + hit.length - offset).clamp(0, text.length);
      if (from > at) parts.add(TextSpan(text: text.substring(at, from)));
      parts.add(
        TextSpan(
          text: text.substring(from, to),
          style: TextStyle(backgroundColor: isCurrent ? active : all),
        ),
      );
      at = to;
    }
    if (at < text.length) parts.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: span.style, recognizer: span.recognizer, children: parts);
  }
}

/// The glass capsule under the top bar: the search field, "2 of 5", previous,
/// next and Done.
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
    return GlassSurface(
      padding: const EdgeInsets.only(left: 14, right: 6),
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: NotesMetrics.barHeight, child: _findRow(colors, controller)),
            if (_replacing && !widget.readOnly)
              SizedBox(height: NotesMetrics.barHeight, child: _replaceRow(colors, controller)),
          ],
        ),
      ),
    );
  }

  Widget _findRow(NotesColors colors, FindController controller) => Row(
    children: [
      Icon(CupertinoIcons.search, size: 18, color: colors.secondaryLabel),
      const SizedBox(width: 8),
      Expanded(
        child: CupertinoTextField.borderless(
          controller: _field,
          autofocus: true,
          padding: EdgeInsets.zero,
          placeholder: 'Find in Note',
          style: NotesText.body.copyWith(color: colors.label),
          placeholderStyle: NotesText.body.copyWith(color: colors.tertiaryLabel),
          cursorColor: colors.accent,
          textInputAction: TextInputAction.search,
          onChanged: controller.setQuery,
          onSubmitted: (_) => controller.step(1),
        ),
      ),
      Text(controller.count, style: NotesText.footnote.copyWith(color: colors.secondaryLabel)),
      BarIcon(
        icon: CupertinoIcons.chevron_up,
        label: 'Previous Match',
        onPressed: controller.matches.isEmpty ? null : () => controller.step(-1),
      ),
      BarIcon(
        icon: CupertinoIcons.chevron_down,
        label: 'Next Match',
        onPressed: controller.matches.isEmpty ? null : () => controller.step(1),
      ),
      if (!widget.readOnly)
        BarIcon(
          icon: CupertinoIcons.arrow_right_arrow_left,
          label: _replacing ? 'Hide Replace' : 'Replace',
          onPressed: () => setState(() => _replacing = !_replacing),
        ),
      GlassTextButton(label: 'Done', onPressed: widget.onDone),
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
            placeholder: 'Replace With',
            style: NotesText.body.copyWith(color: colors.label),
            placeholderStyle: NotesText.body.copyWith(color: colors.tertiaryLabel),
            cursorColor: colors.accent,
            onSubmitted: (_) => controller.replaceCurrent(_replacement.text),
          ),
        ),
        _TextAction(
          label: 'Replace',
          onPressed: enabled ? () => controller.replaceCurrent(_replacement.text) : null,
        ),
        _TextAction(
          label: 'All',
          onPressed: enabled ? () => controller.replaceAll(_replacement.text) : null,
        ),
      ],
    );
  }
}

/// A plain accent-colored text button inside the glass bar.
class _TextAction extends StatelessWidget {
  const _TextAction({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Semantics(
      button: true,
      label: label == 'All' ? 'Replace All' : label,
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
