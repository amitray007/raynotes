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
  const FindBar({super.key, required this.controller, required this.onDone});

  final FindController controller;
  final VoidCallback onDone;

  @override
  State<FindBar> createState() => _FindBarState();
}

class _FindBarState extends State<FindBar> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final controller = widget.controller;
    return SizedBox(
      height: NotesMetrics.barHeight,
      child: GlassSurface(
        padding: const EdgeInsets.only(left: 14, right: 6),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => Row(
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
              Text(
                controller.count,
                style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
              ),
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
              GlassTextButton(label: 'Done', onPressed: widget.onDone),
            ],
          ),
        ),
      ),
    );
  }
}
