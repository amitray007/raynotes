import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable, compute, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/strings.dart';
import '../app.dart';
import '../data/models.dart';
import '../data/note_groups.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'note_actions.dart';
import 'widgets/chrome_bar.dart';
import 'widgets/desktop_list_scrollbar.dart';
import 'widgets/glass.dart';
import 'widgets/note_row.dart';
import 'widgets/route_shown.dart';

Future<void> openSearch(BuildContext context) async {
  final navigator = Navigator.of(context);
  final route = _SearchOverlay();
  if (!chromeBar.beginSearch(route)) return;
  try {
    await navigator.push(route);
  } finally {
    chromeBar.endSearch(route);
  }
}

class _SearchOverlay extends PopupRoute<void> {
  // Once the fade settles, Search covers the previous route completely.
  @override
  bool get opaque => true;

  @override
  void dispose() {
    // A removed navigator can dispose the overlay without popping it.
    WidgetsBinding.instance.addPostFrameCallback((_) => chromeBar.endSearch(this));
    super.dispose();
  }

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 200);

  // Fading the whole screen out made every frame of the keyboard's exit blend
  // a full-screen layer over the live blur of the search bar.
  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => const SearchScreen();

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(
    opacity: animation,
    child: RepaintBoundary(child: child),
  );
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  /// Matches the rendered search summary after a query has been applied.
  static bool showsQuery(Widget widget, String query) =>
      widget is _SearchSummary && widget.query == query;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _query = ValueNotifier('');
  final _scroll = ScrollController();
  late final _results = _SearchResults(query: _query, scroll: _scroll, onOpen: _open);

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changeQuery(String value) {
    final query = value.trim();
    if (query == _query.value) return;
    _query.value = query;
    if (_scroll.hasClients && _scroll.offset != 0) _scroll.jumpTo(0);
  }

  void _close() {
    _focus.unfocus();
    Navigator.of(context).pop();
  }

  void _open(String noteId) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _focus.unfocus();
    unawaited(openNote(context, noteId, fromSearch: true));
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final top = math.max(MediaQuery.paddingOf(context).top, 52.0);
    final bottom =
        math.max(
          MediaQuery.viewInsetsOf(context).bottom,
          MediaQuery.viewPaddingOf(context).bottom,
        ) +
        8;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Material(
        color: colors.groupedBackground,
        child: Stack(
          children: [
            Positioned.fill(top: top, bottom: bottom + NotesMetrics.barHeight + 8, child: _results),
            Positioned(
              left: 8,
              right: 8,
              bottom: bottom,
              child: RepaintBoundary(
                child: Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: NotesMetrics.barHeight,
                        child: GlassSurface(
                          showEdge: true,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: RepaintBoundary(
                            child: Row(
                              children: [
                                Expanded(
                                  // The editable node must inherit the enabled flag on web.
                                  child: MergeSemantics(
                                    child: Semantics(
                                      enabled: true,
                                      child: CupertinoTextField(
                                        controller: _input,
                                        focusNode: _focus,
                                        autofocus: true,
                                        // Search queries do not need a persistent web form.
                                        autofillHints: null,
                                        textInputAction: TextInputAction.search,
                                        placeholder: context.l10n.search,
                                        decoration: const BoxDecoration(),
                                        padding: const EdgeInsetsDirectional.fromSTEB(
                                          5.5,
                                          8,
                                          5.5,
                                          8,
                                        ),
                                        prefix: _searchIcon(context),
                                        style: NotesText.body.copyWith(color: colors.label),
                                        placeholderStyle: NotesText.body.copyWith(
                                          color: colors.secondaryLabel,
                                        ),
                                        onChanged: _changeQuery,
                                      ),
                                    ),
                                  ),
                                ),
                                CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(44, 44),
                                  onPressed: () {
                                    _input.clear();
                                    _changeQuery('');
                                    _focus.requestFocus();
                                  },
                                  child: Icon(
                                    CupertinoIcons.xmark_circle_fill,
                                    color: colors.secondaryLabel,
                                    size: 18,
                                    semanticLabel: CupertinoLocalizations.of(context)
                                        .clearButtonLabel,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    GlassIconButton(
                      icon: CupertinoIcons.xmark,
                      label: context.l10n.closeSearch,
                      showEdge: true,
                      size: NotesMetrics.barHeight,
                      onPressed: _close,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchIcon(BuildContext context) {
    final size = MediaQuery.textScalerOf(context).scale(20);
    final color = CupertinoDynamicColor.resolve(CupertinoColors.secondaryLabel, context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(6, 8, 0, 8),
      child: ListenableBuilder(
        listenable: _focus,
        builder: (context, _) => Icon(
          CupertinoIcons.search,
          size: size >= 30 && _focus.hasFocus ? 0 : size,
          color: color,
        ),
      ),
    );
  }
}

class _SearchResults extends StatefulWidget {
  const _SearchResults({required this.query, required this.scroll, required this.onOpen});

  final ValueListenable<String> query;
  final ScrollController scroll;
  final ValueChanged<String> onOpen;

  @override
  State<_SearchResults> createState() => _SearchResultsState();
}

typedef _SearchText = ({String plainText, String folded});

String _searchableText(NoteListItem note) => switch (note) {
  NoteSummary(:final searchText) => searchText,
  Note() => note.locked ? note.title : note.plainText,
};

Map<String, String> _foldSearchText(Map<String, String> text) =>
    text.map((id, value) => MapEntry(id, value.toLowerCase()));

class _SearchResultsState extends State<_SearchResults> with RouteShownState<_SearchResults> {
  static const _rowCacheLimit = 32;
  static const _inlineCandidateLimit = 32;
  NotesStore? _store;
  StreamSubscription<List<NoteListItem>>? _notesSubscription;
  late Stream<Map<String, String>> _folderNames;
  Map<String, _SearchText> _index = {};
  final _rows = <String, NoteRow>{};
  List<NoteListItem> _notes = const [];
  List<NoteListItem> _matches = const [];
  String? _matchedNeedle = '';
  int _lookup = 0;

  @override
  void initState() {
    super.initState();
    widget.query.addListener(_updateMatches);
  }

  @override
  void dispose() {
    widget.query.removeListener(_updateMatches);
    unawaited(_notesSubscription?.cancel());
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store;
    if (store == _store) return;
    _store = store;
    _lookup++;
    unawaited(_notesSubscription?.cancel());
    _notes = const [];
    _matchedNeedle = '';
    _matches = const [];
    _index = {};
    _rows.clear();
    _folderNames = store.watchFolders().map((folders) => {for (final f in folders) f.id: f.name});
    _notesSubscription =
        whileShown<List<NoteListItem>>(kIsWeb ? store.watchNoteSummaries : store.watchNotes).listen(
          _replaceNotes,
          onError: (Object error) => debugPrint('Raynotes: could not load notes for search'),
        );
  }

  void _replaceNotes(List<NoteListItem> notes) {
    final currentIds = notes.map((note) => note.id).toSet();
    _rows.removeWhere((id, _) => !currentIds.contains(id));
    for (final note in notes) {
      if (note.locked && _rows[note.id]?.note.locked == false) _rows.remove(note.id);
    }
    _prepareIndex(notes);
    _notes = sortNotes(notes, NoteSort.dateEdited);
    _matchedNeedle = null;
    _matches = const [];
    _updateMatches();
  }

  void _prepareIndex(List<NoteListItem> notes) {
    final entries = <String, _SearchText>{};
    final missing = <String, String>{};
    for (final note in notes) {
      final entry = _index[note.id];
      // On web, compute runs on the UI thread. Fold uncached text in the
      // existing time-sliced query scan so opening Search can paint first.
      if (kIsWeb && entry == null) continue;
      final text = _searchableText(note);
      if (entry != null && entry.plainText == text) {
        entries[note.id] = entry;
      } else if (!kIsWeb) {
        missing[note.id] = text;
      }
    }
    _index = entries;
    if (missing.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_index, entries)) unawaited(_warmIndex(entries, missing));
    });
  }

  Future<void> _warmIndex(Map<String, _SearchText> entries, Map<String, String> missing) async {
    try {
      final folded = await compute(_foldSearchText, missing, debugLabel: 'Index note search text');
      if (!mounted || !identical(_index, entries)) return;
      for (final entry in folded.entries) {
        entries[entry.key] = (plainText: missing[entry.key]!, folded: entry.value);
      }
    } catch (_) {
      // Queries still fold any text the background index could not prepare.
      debugPrint('Raynotes: could not prewarm search text');
    }
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: StreamBuilder<Map<String, String>>(
      stream: _folderNames,
      builder: (context, folders) => _results(widget.query.value, folders.data ?? const {}),
    ),
  );

  bool _matchesText(NoteListItem note, String needle) {
    final entry = _index[note.id];
    if (entry != null) return entry.folded.contains(needle);
    final text = _searchableText(note);
    final folded = text.toLowerCase();
    _index[note.id] = (plainText: text, folded: folded);
    return folded.contains(needle);
  }

  void _updateMatches() {
    final lookup = ++_lookup;
    final notes = _notes;
    final needle = widget.query.value.toLowerCase();
    final previousNeedle = _matchedNeedle;
    final narrows =
        previousNeedle != null && previousNeedle.isNotEmpty && needle.startsWith(previousNeedle);
    final candidates = narrows ? _matches : notes;
    final tag = needle.startsWith('#') ? needle.substring(1) : null;
    bool matches(NoteListItem note) =>
        tag != null ? note.tags.any((value) => value.startsWith(tag)) : _matchesText(note, needle);
    void publish(List<NoteListItem> results) => setState(() {
      _matchedNeedle = needle;
      _matches = results;
    });

    if (needle == previousNeedle) {
      publish(_matches);
    } else if (needle.isEmpty) {
      publish(notes.take(10).toList());
    } else if (candidates.length <= _inlineCandidateLimit) {
      publish(candidates.where(matches).toList());
    } else {
      setState(() {});
      unawaited(_scanMatches(lookup, candidates, matches, publish));
    }
  }

  Future<void> _scanMatches(
    int lookup,
    List<NoteListItem> candidates,
    bool Function(NoteListItem) matches,
    void Function(List<NoteListItem>) publish,
  ) async {
    // Let input and frames run between slices, and stop when this lookup is superseded.
    await Future<void>.delayed(Duration.zero);
    if (!mounted || lookup != _lookup) return;
    final results = <NoteListItem>[];
    final slice = Stopwatch()..start();
    for (final note in candidates) {
      if (matches(note)) results.add(note);
      if (slice.elapsedMicroseconds >= 3000) {
        await Future<void>.delayed(Duration.zero);
        if (!mounted || lookup != _lookup) return;
        slice.reset();
      }
    }
    publish(results);
  }

  Widget _results(String query, Map<String, String> folders) {
    final needle = query.toLowerCase();
    final current = needle == _matchedNeedle;
    final results = current ? _matches : const <NoteListItem>[];
    return DesktopListScrollbar(
      controller: widget.scroll,
      child: CustomScrollView(
        controller: widget.scroll,
        physics: const BouncingScrollPhysics(),
        slivers: [
          if (current)
            SliverToBoxAdapter(
              child: _SearchSummary(query: query, count: results.length),
            ),
          NoteSliver(
            notes: results,
            folderLine: true,
            rowBuilder: (note) => _row(
              note,
              note.folderId == defaultFolderId ? context.l10n.notes : folders[note.folderId],
              needle,
            ),
          ),
        ],
      ),
    );
  }

  NoteRow _row(NoteListItem note, String? folderName, String needle) {
    final title = note.title.isEmpty ? context.l10n.newNote : note.title;
    final highlighted = title.toLowerCase().contains(needle) ? needle : '';
    final cached = _rows.remove(note.id);
    if (cached != null &&
        identical(cached.note, note) &&
        cached.folderName == folderName &&
        cached.highlight == highlighted) {
      return _rows[note.id] = cached;
    }
    if (_rows.length == _rowCacheLimit) _rows.remove(_rows.keys.first);
    return _rows[note.id] = NoteRow(
      note: note,
      folderName: folderName,
      highlight: highlighted,
      onTap: () => widget.onOpen(note.id),
    );
  }
}

class _SearchSummary extends StatelessWidget {
  const _SearchSummary({required this.query, required this.count});

  final String query;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final title = query.isEmpty
        ? context.l10n.recentNotes
        : count == 0
        ? context.l10n.noResultFound
        : context.l10n.notes;
    return Padding(
      padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 0, NotesMetrics.gutter, 9),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: NotesText.title3.copyWith(color: colors.label)),
            ),
          ),
          if (query.isNotEmpty && count > 0)
            Text(
              context.l10n.searchResultCount(count),
              style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
            ),
        ],
      ),
    );
  }
}
