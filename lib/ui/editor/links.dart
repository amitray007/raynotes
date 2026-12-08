import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';

import '../../l10n/strings.dart';
import '../../app.dart';
import '../../data/models.dart';
import '../../theme/tokens.dart';
import '../note_actions.dart';
import '../widgets/glass.dart';
import 'editor_commands.dart';

/// Opens the Add Link sheet for the current selection and applies it.
/// With [pickNote], the sheet starts on the list of notes (the `>>` shortcut).
Future<void> editLinkAtSelection(
  BuildContext context,
  EditorState editor, {
  bool pickNote = false,
  String? currentNoteId,
}) async {
  final selection = editor.selection;
  if (selection == null) return;
  final existing = linkAt(editor, selection);
  final result = await showLinkSheet(
    context,
    url: existing ?? '',
    name: selection.isSingle ? editor.getTextInSelection(selection).join() : '',
    editing: existing != null,
    pickNote: pickNote,
    currentNoteId: currentNoteId,
  );
  if (result == null) return;
  if (result.url.isEmpty) {
    await removeLink(editor, selection);
  } else {
    await setLink(editor, selection, name: result.name, url: result.url);
  }
}

/// The Notes "Add Link" sheet: a web address or a note, and an optional
/// name. An empty address in the result means Remove Link.
Future<({String name, String url})?> showLinkSheet(
  BuildContext context, {
  String url = '',
  String name = '',
  bool editing = false,
  bool pickNote = false,
  String? currentNoteId,
}) {
  return showCupertinoModalPopup<({String name, String url})>(
    context: context,
    builder: (context) => _LinkSheet(
      url: url,
      name: name,
      editing: editing,
      pickNote: pickNote,
      currentNoteId: currentNoteId,
    ),
  );
}

/// Makes linked text open on tap. A long press selects it as usual, and the
/// link button in the format panel then edits or removes it.
TextSpanDecoratorForAttribute notesLinkDecorator() {
  return (context, node, index, text, before, after) {
    final href = text.attributes?[AppFlowyRichTextKeys.href] as String?;
    if (href == null) return before;
    // A long press is for selecting the text, so only a short tap opens it.
    var downAt = DateTime(0);
    final recognizer = TapGestureRecognizer()
      ..onTapDown = (_) {
        downAt = DateTime.now();
      }
      ..onTapUp = (_) {
        if (DateTime.now().difference(downAt) >= kLongPressTimeout) return;
        final noteId = noteIdFromLink(href);
        if (noteId != null) {
          openNote(context, noteId);
        } else {
          safeLaunchUrl(href);
        }
      };
    return TextSpan(style: before.style, text: text.text, recognizer: recognizer);
  };
}

class _LinkSheet extends StatefulWidget {
  const _LinkSheet({
    required this.url,
    required this.name,
    required this.editing,
    required this.pickNote,
    this.currentNoteId,
  });

  final String url;
  final String name;
  final bool editing;
  final bool pickNote;

  /// The note being edited, left out of the note list.
  final String? currentNoteId;

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet> {
  late final _noteLinkId = noteIdFromLink(widget.url);
  late final _url = TextEditingController(text: _noteLinkId == null ? widget.url : '');
  late final _name = TextEditingController(text: widget.name);

  /// The note this link points to while Link To shows its title.
  String? _noteId;
  String _noteTitle = '';
  List<Note> _matches = const [];
  int _query = 0;

  @override
  void initState() {
    super.initState();
    _url.addListener(_onUrlChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    final store = AppScope.of(context).store;
    final id = _noteLinkId;
    if (id != null) {
      final note = await store.note(id);
      if (!mounted) return;
      _noteId = id;
      _noteTitle = note?.title ?? context.l10n.deletedNote;
      _url.text = _noteTitle;
    } else if (widget.pickNote) {
      await _search('');
    }
  }

  void _onUrlChanged() {
    final text = _url.text.trim();
    if (_noteId != null && text == _noteTitle) return;
    _noteId = null;
    _search(text);
  }

  /// Notes matching what is typed in Link To. Web addresses skip the search.
  Future<void> _search(String text) async {
    final looksLikeUrl = text.contains('.') || text.contains(':') || text.contains('/');
    final query = ++_query;
    final store = AppScope.of(context).store;
    List<Note> notes;
    if (looksLikeUrl) {
      notes = const [];
    } else if (text.isEmpty) {
      notes = widget.pickNote ? await store.recentNotes(limit: 6) : const [];
    } else {
      notes = await store.search(text);
    }
    notes = notes.where((n) => n.id != widget.currentNoteId).take(5).toList();
    if (mounted && query == _query) setState(() => _matches = notes);
  }

  void _pick(Note note) {
    _noteId = note.id;
    _noteTitle = note.title;
    _url.text = note.title;
    if (_name.text.trim().isEmpty) _name.text = note.title;
    setState(() => _matches = const []);
    if (widget.pickNote) _done();
  }

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final noteId = _noteId;
    if (noteId != null) {
      final name = _name.text.trim();
      Navigator.of(context).pop((name: name.isEmpty ? _noteTitle : name, url: noteLink(noteId)));
      return;
    }
    if (_url.text.trim().isEmpty) return;
    Navigator.of(context).pop((name: _name.text.trim(), url: _url.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final media = MediaQuery.of(context);
    // A popup has no Material ancestor, so text needs a default style here.
    return DefaultTextStyle(
      style: NotesText.body.copyWith(color: colors.label, decoration: TextDecoration.none),
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Container(
          decoration: BoxDecoration(
            color: colors.groupedBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + media.padding.bottom),
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    GlassIconButton(
                      icon: CupertinoIcons.xmark,
                      label: context.l10n.cancel,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Text(
                        widget.editing ? context.l10n.editLink : context.l10n.addLink,
                        textAlign: TextAlign.center,
                        style: NotesText.headline.copyWith(color: colors.label),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: _url,
                      builder: (context, value, _) => GlassIconButton(
                        icon: CupertinoIcons.checkmark,
                        label: context.l10n.done,
                        filled: true,
                        onPressed: value.text.trim().isEmpty ? null : _done,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  decoration: BoxDecoration(
                    color: colors.cell,
                    borderRadius: BorderRadius.circular(NotesMetrics.groupRadius),
                  ),
                  child: Column(
                    children: [
                      _Field(
                        label: context.l10n.linkTo,
                        controller: _url,
                        placeholder: context.l10n.urlOrNoteTitle,
                        autofocus: widget.url.isEmpty,
                        keyboardType: TextInputType.url,
                        onSubmitted: _done,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: Container(height: 0.5, color: colors.separator),
                      ),
                      _Field(
                        label: context.l10n.name,
                        controller: _name,
                        placeholder: context.l10n.optional,
                        onSubmitted: _done,
                      ),
                    ],
                  ),
                ),
                if (_matches.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    decoration: BoxDecoration(
                      color: colors.cell,
                      borderRadius: BorderRadius.circular(NotesMetrics.groupRadius),
                    ),
                    child: Column(
                      children: [
                        for (final (i, note) in _matches.indexed)
                          _NoteMatch(note: note, first: i == 0, onTap: () => _pick(note)),
                      ],
                    ),
                  ),
                ],
                if (widget.editing)
                  CupertinoButton(
                    onPressed: () => Navigator.of(context).pop((name: '', url: '')),
                    child: Text(
                      context.l10n.removeLink,
                      style: NotesText.body.copyWith(color: colors.destructive),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    required this.placeholder,
    required this.onSubmitted,
    this.autofocus = false,
    this.keyboardType,
  });

  final String label;
  final TextEditingController controller;
  final String placeholder;
  final VoidCallback onSubmitted;
  final bool autofocus;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return SizedBox(
      height: NotesMetrics.rowHeight,
      child: Row(
        children: [
          const SizedBox(width: 16),
          SizedBox(
            width: 76,
            child: Text(label, style: NotesText.body.copyWith(color: colors.label)),
          ),
          Expanded(
            child: CupertinoTextField.borderless(
              controller: controller,
              placeholder: placeholder,
              autofocus: autofocus,
              keyboardType: keyboardType,
              autocorrect: keyboardType != TextInputType.url,
              style: NotesText.body.copyWith(color: colors.label),
              placeholderStyle: NotesText.body.copyWith(color: colors.tertiaryLabel),
              onSubmitted: (_) => onSubmitted(),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}

class _NoteMatch extends StatelessWidget {
  const _NoteMatch({required this.note, required this.first, required this.onTap});

  final Note note;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: NotesMetrics.rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          border: first ? null : Border(top: BorderSide(color: colors.separator, width: 0.5)),
        ),
        child: Row(
          children: [
            Icon(CupertinoIcons.doc_text, size: 20, color: colors.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                note.title.isEmpty ? context.l10n.newNote : note.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: NotesText.body.copyWith(color: colors.label),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
