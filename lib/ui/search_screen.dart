import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/note_content.dart';
import '../theme/tokens.dart';
import 'note_actions.dart';
import 'notes_screen.dart';
import 'widgets/inset_group.dart';
import 'widgets/note_row.dart';

Future<void> openSearch(BuildContext context) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    pageBuilder: (_, _, _) => const SearchScreen(),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    transitionDuration: const Duration(milliseconds: 200),
  ),
);

enum _Filter { checklists, photos, pinned, locked }

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();
  _Filter? _filter;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final store = AppScope.of(context).store;
    return Scaffold(
      backgroundColor: colors.groupedBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoSearchTextField(
                      controller: _query,
                      autofocus: true,
                      onChanged: (_) => setState(() => _filter = null),
                      style: NotesText.body.copyWith(color: colors.label),
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('Cancel', style: NotesText.body.copyWith(color: colors.accent)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: StreamBuilder<List<Note>>(
                stream: store.watchNotes(),
                builder: (context, snap) {
                  final notes = snap.data ?? const <Note>[];
                  final query = _query.text.trim();
                  if (query.isEmpty && _filter == null) return _suggestions(context, notes);
                  final results = _filterNotes(notes, query);
                  return ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      InsetGroup(
                        separatorIndent: 20,
                        header: SectionHeader(title: results.isEmpty ? 'No Results' : 'Notes'),
                        children: [
                          for (final note in results)
                            NoteRow(note: note, onTap: () => openNote(context, note.id)),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Note> _filterNotes(List<Note> notes, String query) {
    final needle = query.toLowerCase();
    return notes.where((note) {
      if (_filter == _Filter.checklists && !hasChecklist(note.document)) return false;
      if (_filter == _Filter.photos && firstImage(note.document) == null) return false;
      if (_filter == _Filter.pinned && !note.pinned) return false;
      if (_filter == _Filter.locked && !note.locked) return false;
      return needle.isEmpty || note.plainText.toLowerCase().contains(needle);
    }).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Widget _suggestions(BuildContext context, List<Note> notes) {
    final tags = notes.expand((n) => n.tags).toSet().toList()..sort();
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        InsetGroup(
          header: const SectionHeader(title: 'Suggested'),
          children: [
            ListRow(
              title: 'Notes with Checklists',
              icon: CupertinoIcons.checkmark_circle,
              onTap: () => setState(() => _filter = _Filter.checklists),
            ),
            ListRow(
              title: 'Notes with Photos',
              icon: CupertinoIcons.photo,
              onTap: () => setState(() => _filter = _Filter.photos),
            ),
            ListRow(
              title: 'Pinned Notes',
              icon: CupertinoIcons.pin,
              onTap: () => setState(() => _filter = _Filter.pinned),
            ),
            ListRow(
              title: 'Locked Notes',
              icon: CupertinoIcons.lock,
              onTap: () => setState(() => _filter = _Filter.locked),
            ),
            for (final tag in tags)
              ListRow(
                title: '#$tag',
                icon: CupertinoIcons.number,
                onTap: () => Navigator.of(context).pushReplacement(
                  MaterialPageRoute<void>(builder: (_) => NotesScreen(scope: TagScope(tag))),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
