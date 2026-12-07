import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/note_groups.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'note_actions.dart';
import 'widgets/chrome_bar.dart';
import 'widgets/glass.dart';
import 'widgets/note_row.dart';

Future<void> openSearch(BuildContext context) async {
  final navigator = Navigator.of(context);
  final route = _SearchOverlay();
  if (!chromeBar.beginSearch(route)) return;
  try {
    final noteId = await navigator.push(route);
    await route.completed;
    if (noteId != null && navigator.mounted) {
      // Dismiss search before entering the editor so it cannot take focus back.
      openNote(navigator.context, noteId);
    }
  } finally {
    chromeBar.endSearch(route);
  }
}

class _SearchOverlay extends PopupRoute<String> {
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
  ) => FadeTransition(opacity: animation, child: child);
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _input = TextEditingController();
  final _query = ValueNotifier('');
  final _scroll = ScrollController();
  NotesStore? _store;
  late Stream<List<Note>> _notes;
  late Stream<Map<String, String>> _folderNames;
  final _index = <String, ({String plainText, String folded})>{};
  final _rows = <String, NoteRow>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store;
    if (store == _store) return;
    _store = store;
    _folderNames = store.watchFolders().map((folders) => {for (final f in folders) f.id: f.name});
    _notes = store.watchNotes().map((notes) {
      final currentIds = notes.map((note) => note.id).toSet();
      _index.removeWhere((id, _) => !currentIds.contains(id));
      _rows.removeWhere((id, _) => !currentIds.contains(id));
      for (final note in notes) {
        final text = note.locked ? note.title : note.plainText;
        if (_index[note.id]?.plainText == text) continue;
        _index[note.id] = (plainText: text, folded: text.toLowerCase());
      }
      return sortNotes(notes, NoteSort.dateEdited);
    });
  }

  @override
  void dispose() {
    _input.dispose();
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

  void _close([String? noteId]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(noteId);
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final media = MediaQuery.of(context);
    final bottom = math.max(media.viewInsets.bottom, media.viewPadding.bottom) + 8;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Material(
        color: colors.groupedBackground,
        child: Stack(
          children: [
            Positioned.fill(
              top: math.max(media.padding.top, 52),
              bottom: bottom + NotesMetrics.barHeight + 8,
              child: StreamBuilder<Map<String, String>>(
                stream: _folderNames,
                builder: (context, folders) => StreamBuilder<List<Note>>(
                  stream: _notes,
                  builder: (context, snapshot) => ValueListenableBuilder(
                    valueListenable: _query,
                    builder: (context, query, _) =>
                        _results(query, snapshot.data ?? const [], folders.data ?? const {}),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: bottom,
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: NotesMetrics.barHeight,
                      child: GlassSurface(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: CupertinoSearchTextField(
                          controller: _input,
                          autofocus: true,
                          decoration: const BoxDecoration(),
                          style: NotesText.body.copyWith(color: colors.label),
                          placeholderStyle: NotesText.body.copyWith(color: colors.secondaryLabel),
                          onChanged: _changeQuery,
                          suffixMode: OverlayVisibilityMode.always,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GlassIconButton(
                    icon: CupertinoIcons.xmark,
                    label: 'Close Search',
                    size: NotesMetrics.barHeight,
                    onPressed: _close,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _results(String query, List<Note> notes, Map<String, String> folders) {
    final needle = query.toLowerCase();
    final tagPrefix = needle.startsWith('#') ? needle.substring(1) : null;
    final results = needle.isEmpty
        ? notes.take(10).toList()
        : [
            for (final note in notes)
              if (tagPrefix != null
                  ? note.tags.any((tag) => tag.startsWith(tagPrefix))
                  : _index[note.id]?.folded.contains(needle) ?? false)
                note,
          ];
    final title = query.isEmpty
        ? 'Recent Notes'
        : results.isEmpty
        ? 'No result found'
        : 'Notes';
    final colors = NotesColors.of(context);
    return CustomScrollView(
      controller: _scroll,
      physics: const BouncingScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 0, NotesMetrics.gutter, 9),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: NotesText.title3.copyWith(color: colors.label)),
                  ),
                ),
                if (query.isNotEmpty && results.isNotEmpty)
                  Text(
                    '${results.length} Found',
                    style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                  ),
              ],
            ),
          ),
        ),
        NoteSliver(
          notes: results,
          rowBuilder: (note) => _row(note, folders[note.folderId], needle),
        ),
      ],
    );
  }

  NoteRow _row(Note note, String? folderName, String needle) {
    final title = note.title.isEmpty ? 'New Note' : note.title;
    final highlighted = title.toLowerCase().contains(needle) ? needle : '';
    final cached = _rows[note.id];
    if (cached != null &&
        identical(cached.note, note) &&
        cached.folderName == folderName &&
        cached.highlight == highlighted) {
      return cached;
    }
    return _rows[note.id] = NoteRow(
      note: note,
      folderName: folderName,
      highlight: highlighted,
      onTap: () => _close(note.id),
    );
  }
}
