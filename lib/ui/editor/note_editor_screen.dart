import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../data/preferences.dart';
import '../../data/note_groups.dart';
import '../../theme/tokens.dart';
import '../../data/note_lock.dart';
import '../lock_ui.dart';
import '../note_actions.dart';
import '../note_sharing.dart';
import '../widgets/action_menu.dart';
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import 'attachments.dart';
import 'collapsible.dart';
import 'editor_commands.dart';
import 'editor_shortcuts.dart';
import 'editor_style.dart';
import 'editor_toolbar.dart';
import 'find_in_note.dart';
import 'note_options.dart';
import 'links.dart';

const _saveDelay = Duration(milliseconds: 400);

class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({super.key, required this.noteId, this.isNew = false});

  final String noteId;
  final bool isNew;

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> with WidgetsBindingObserver {
  EditorState? _editor;
  Note? _note;
  StreamSubscription<EditorTransactionValue>? _changes;
  StreamSubscription<Note?>? _stored;
  StreamSubscription<CheckedSort>? _checkedSortChanges;
  CheckedSort _checkedSort = CheckedSort.manual;
  Timer? _saveTimer;
  bool _dirty = false;
  bool _saving = false;
  bool _formatOpen = false;
  bool _loadStarted = false;

  /// Set while Find in Note is open.
  FindController? _find;

  /// The key of a locked note while it is open. Saves seal the note with it.
  NoteKey? _key;
  final _scroll = ScrollController();
  late AppScope _scope;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = AppScope.of(context);
    if (!_loadStarted) {
      _loadStarted = true;
      _scope.locker.addListener(_onLockChanged);
      _load();
    }
  }

  StreamSubscription<int>? _fontChanges;
  int _fontStep = defaultFontStep;

  Future<void> _load() async {
    _fontChanges = _scope.store.watchFontStep().listen((step) {
      if (mounted && step != _fontStep) setState(() => _fontStep = step);
    });
    _checkedSortChanges = _scope.store.watchCheckedSort().listen((value) => _checkedSort = value);
    final note = await _scope.store.note(widget.noteId);
    if (!mounted) return;
    if (note == null || !note.visible) {
      Navigator.of(context).maybePop();
      return;
    }
    if (note.locked) {
      await _openLocked(note);
    } else {
      _attach(note);
    }
    if (!mounted) return;
    _stored = _scope.store.watchNote(widget.noteId).listen(_onStoredNote);
    if (widget.isNew) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _editor?.selection = Selection.collapsed(Position(path: [0]));
      });
    }
  }

  /// Opens a locked note with the session key, or asks for the password
  /// when [ask] is set. Without a key the note shows as locked.
  Future<void> _openLocked(Note note, {bool ask = false}) async {
    final locker = _scope.locker;
    var key = await locker.keyFor(note.lock!);
    if (key == null && ask && mounted) {
      final password = await askNotesPassword(context);
      if (password == null || !mounted) return;
      key = await locker.unlock(note.lock!, password);
      if (key == null) {
        if (mounted) await showWrongPassword(context);
        return;
      }
    }
    final document = key == null ? null : await locker.open(note.lock!, key);
    if (!mounted) return;
    if (document == null) {
      _detach();
      setState(() {
        _note = note;
        _key = null;
      });
      return;
    }
    _key = key;
    _attach(note, document: document);
  }

  /// Hides an open locked note when the session locks, after saving it.
  void _onLockChanged() {
    final note = _note;
    if (!mounted || note == null || !note.locked || _editor == null) return;
    if (_scope.locker.isUnlocked) return;
    _save().whenComplete(() {
      if (!mounted) return;
      _detach();
      setState(() {
        _key = null;
        _formatOpen = false;
      });
    });
  }

  /// [document] is the decrypted text of a locked note.
  void _attach(Note note, {Map<String, Object?>? document}) {
    _detach();
    final editor = EditorState(
      document: Document.fromJson(Map<String, dynamic>.from(document ?? note.document)),
    );
    _changes = editor.transactionStream.listen((_) => _scheduleSave());
    editor.selectionNotifier.addListener(_onSelection);
    setState(() {
      _note = note;
      _editor = editor;
    });
  }

  void _detach() {
    _closeFind();
    _changes?.cancel();
    _editor?.selectionNotifier.removeListener(_onSelection);
    _editor?.dispose();
    _editor = null;
  }

  /// Shows an edit that sync brought in from another device. Unsaved local
  /// edits win instead: they are newer and reach the server on the next push.
  void _onStoredNote(Note? stored) {
    final current = _note;
    if (!mounted || stored == null || current == null || _saving) return;
    if (!stored.visible) {
      Navigator.of(context).maybePop();
      return;
    }
    final remoteIsNewer = stored.updatedAt > current.updatedAt;
    if (!remoteIsNewer || _dirty) return;
    if (stored.locked) {
      _openLocked(stored);
    } else {
      _key = null;
      _attach(stored);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The OS can end the app after it leaves the foreground without disposing
    // this screen, so unsaved edits are written now.
    if (state != AppLifecycleState.resumed) _save();
  }

  void _onSelection() {
    if (_editor?.selection == null && _formatOpen) {
      setState(() => _formatOpen = false);
    } else {
      setState(() {});
    }
  }

  void _scheduleSave() {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDelay, _save);
  }

  Future<void> _save() async {
    final editor = _editor;
    _saveTimer?.cancel();
    if (editor == null || !_dirty) return;
    _dirty = false;
    _saving = true;
    try {
      final updated = await _writeDocument(Map<String, Object?>.from(editor.document.toJson()));
      _scope.sync.noteLocalChange();
      if (mounted && updated != null) setState(() => _note = updated);
    } finally {
      _saving = false;
    }
  }

  /// Stores the note: sealed with its key when locked, in the clear otherwise.
  Future<Note?> _writeDocument(Map<String, Object?> document) async {
    if (!(_note?.locked ?? false)) return _scope.store.updateDocument(widget.noteId, document);
    final key = _key;
    if (key == null) return null;
    final envelope = await _scope.locker.seal(document, key);
    return _scope.store.saveLocked(widget.noteId, envelope, readNoteText(document).title);
  }

  /// Saves pending edits; an empty note is discarded, as Notes does.
  Future<void> _flushOnExit() async {
    final scope = _scope;
    _saveTimer?.cancel();
    final editor = _editor;
    if (editor == null) return;
    final document = Map<String, Object?>.from(editor.document.toJson());
    final empty =
        readNoteText(document).plainText.trim().isEmpty &&
        !hasChecklist(document) &&
        !_hasBlock(document, const {'divider', 'table', 'image'});
    if (empty && !(_note?.locked ?? false)) {
      await scope.store.purgeNote(widget.noteId);
    } else if (_dirty) {
      await _writeDocument(document);
    }
    scope.sync.noteLocalChange();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scope.locker.removeListener(_onLockChanged);
    _flushOnExit();
    _stored?.cancel();
    _checkedSortChanges?.cancel();
    _fontChanges?.cancel();
    _detach();
    _scroll.dispose();
    super.dispose();
  }

  void _openFind() {
    final editor = _editor;
    if (editor == null) return;
    editor.selection = null;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _formatOpen = false;
      _find = FindController(editor);
    });
  }

  void _closeFind() {
    final find = _find;
    if (find == null) return;
    _find = null;
    find.close();
    find.dispose();
    if (mounted) setState(() {});
  }

  void _done() {
    _editor?.selection = null;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _formatOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final editor = _editor;
    final note = _note;
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final editing = editor?.selection != null && note?.readOnly != true;
    final find = _find;
    final scale = effectiveNoteScale(note?.textSize ?? NoteTextSize.standard, _fontStep);
    return Scaffold(
      backgroundColor: colors.editorBackground,
      resizeToAvoidBottomInset: false,
      body: note == null
          ? const SizedBox.shrink()
          : editor == null
          ? (note.locked
                ? _LockedView(
                    onBack: () => Navigator.of(context).maybePop(),
                    onView: () => _openLocked(note, ask: true),
                  )
                : const SizedBox.shrink())
          : Stack(
              children: [
                Positioned.fill(
                  child: AppFlowyEditor(
                    editorState: editor,
                    editable: !note.readOnly,
                    editorScrollController: EditorScrollController(
                      editorState: editor,
                      scrollController: _scroll,
                    ),
                    editorStyle: notesEditorStyle(
                      colors,
                      links: notesLinkDecorator(),
                      find: find,
                      scale: scale,
                    ),
                    commandShortcutEvents: notesCommandShortcuts(
                      onLink: () => editLinkAtSelection(context, editor),
                    ),
                    characterShortcutEvents: [
                      quickNoteLinkEvent(
                        () => editLinkAtSelection(
                          context,
                          editor,
                          pickNote: true,
                          currentNoteId: widget.noteId,
                        ),
                      ),
                      ...standardCharacterShortcutEvents,
                    ],
                    blockComponentBuilders: notesBlockBuilders(
                      colors,
                      scale: scale,
                      readOnly: note.readOnly,
                      onChecked: (item) {
                        if (_checkedSort == CheckedSort.automatic) sinkCheckedItem(editor, item);
                      },
                    ),
                    autoScrollTopInset: media.padding.top + 64,
                    blockWrapper: collapsibleBlockWrapper(editor),
                    header: _DateLine(
                      text: editorDate(note.editedAt),
                      readOnly: note.readOnly,
                      top: media.padding.top + 64,
                      colors: colors,
                    ),
                    footer: Listener(
                      behavior: HitTestBehavior.opaque,
                      // A raw listener: the editor's own gestures clear the
                      // selection on this tap, so the caret is placed after them.
                      onPointerUp: (_) =>
                          WidgetsBinding.instance.addPostFrameCallback((_) => _editAtEnd()),
                      child: SizedBox(height: keyboard + 160 + media.size.height / 2),
                    ),
                  ),
                ),
                _TopFade(height: media.padding.top + 64, color: colors.editorBackground),
                Positioned(
                  top: media.padding.top + 8,
                  left: NotesMetrics.gutter,
                  right: NotesMetrics.gutter,
                  child: find != null
                      ? FindBar(controller: find, onDone: _closeFind, readOnly: note.readOnly)
                      : _TopBar(
                          editing: editing,
                          editor: editor,
                          onBack: () => Navigator.of(context).maybePop(),
                          menuActions: _menuActions(note),
                          headerActions: _headerActions(note),
                          onMenuChoice: (choice) => _onMenuChoice(choice, note),
                          onShare: (format) => shareNoteAs(context, _currentNote(), format),
                          onDone: _done,
                        ),
                ),
                if (find == null)
                  Positioned(
                    left: NotesMetrics.gutter / 2,
                    right: NotesMetrics.gutter / 2,
                    bottom: editing && keyboard > 0 ? keyboard + 6 : media.padding.bottom + 12,
                    child: editing
                        ? KeyboardToolbar(
                            editor: editor,
                            formatOpen: _formatOpen,
                            onToggleFormat: () => setState(() => _formatOpen = !_formatOpen),
                            onDismiss: _done,
                            onAttachOpen: () => _attachCaret = editor.selection,
                            onAttach: (source) => attachPhoto(
                              context,
                              editor,
                              source,
                              () => editor.selection = _attachCaret,
                            ),
                          )
                        : IdleToolbar(
                            onChecklist: () => _startEditingThen(toggleChecklist),
                            onTable: () => _startEditingThen(insertTable),
                            onAttach: (source) => attachPhoto(context, editor, source, _editAtEnd),
                            onCompose: () => createAndOpenNote(context, folderId: note.folderId),
                          ),
                  ),
              ],
            ),
    );
  }

  /// The caret when the attach menu opened; the menu may clear the selection.
  Selection? _attachCaret;

  Note _currentNote() {
    final document = Map<String, Object?>.from(_editor!.document.toJson());
    return _note!.copyWith(document: document);
  }

  /// Places the caret at the end of the note, as a tap below the text does in Notes.
  void _editAtEnd() {
    final editor = _editor!;
    // The last line that shows: lines under a collapsed heading are skipped.
    final last = editor.document.root.children.lastWhere(
      (node) => !isHiddenByCollapse(node),
      orElse: () => editor.document.root.children.last,
    );
    editor.selection = Selection.collapsed(
      Position(path: last.path, offset: last.delta?.length ?? 0),
    );
  }

  Future<void> _startEditingThen(Future<void> Function(EditorState) command) async {
    _editAtEnd();
    await command(_editor!);
  }

  /// Rewrites the whole note, saves it and reloads the editor with it.
  Future<void> _rewriteDocument(Map<String, Object?> Function(Map<String, Object?>) change) async {
    final editor = _editor;
    if (editor == null) return;
    _saveTimer?.cancel();
    _dirty = false;
    final next = change(Map<String, Object?>.from(editor.document.toJson()));
    final updated = await _writeDocument(next);
    _scope.sync.noteLocalChange();
    if (mounted && updated != null) _attach(updated, document: next);
  }

  Future<void> _lockNote() async {
    if (!await ensureNotesPassword(context) || !mounted || _editor == null) return;
    final key = await _scope.locker.newKey();
    _saveTimer?.cancel();
    _dirty = false;
    final document = Map<String, Object?>.from(_editor!.document.toJson());
    final envelope = await _scope.locker.seal(document, key);
    final updated = await _scope.store.saveLocked(
      widget.noteId,
      envelope,
      readNoteText(document).title,
    );
    _scope.sync.noteLocalChange();
    if (mounted && updated != null) {
      setState(() {
        _key = key;
        _note = updated;
      });
      showToast(context, 'Note Locked');
    }
  }

  Future<void> _removeLock() async {
    if (_editor == null) return;
    _saveTimer?.cancel();
    _dirty = false;
    final document = Map<String, Object?>.from(_editor!.document.toJson());
    final updated = await _scope.store.removeLock(widget.noteId, document);
    _scope.sync.noteLocalChange();
    if (mounted && updated != null) {
      setState(() {
        _key = null;
        _note = updated;
      });
    }
  }

  List<MenuAction<String>> _menuActions(Note note) {
    final checked = !note.readOnly && hasCheckedItems(_currentNote().document);
    return [
      const MenuAction('find', 'Find in Note', icon: CupertinoIcons.search),
      const MenuAction('move', 'Move', icon: NotesIcons.move),
      const MenuAction('options', 'Note Options', icon: CupertinoIcons.slider_horizontal_3),
      const MenuAction('duplicate', 'Duplicate', icon: CupertinoIcons.square_on_square),
      const MenuAction('markdown', 'Copy as Markdown', icon: CupertinoIcons.doc_on_doc),
      if (checked)
        const MenuAction('uncheck', 'Uncheck All', icon: CupertinoIcons.checkmark_circle),
      if (checked)
        const MenuAction(
          'sortChecked',
          'Move Checked to Bottom',
          icon: CupertinoIcons.arrow_down_to_line,
        ),
      const MenuAction(
        'delete',
        'Delete',
        icon: NotesIcons.trash,
        destructive: true,
        dividerBefore: true,
      ),
    ];
  }

  /// The icon row at the top of the menu.
  List<MenuAction<String>> _headerActions(Note note) => [
    const MenuAction('share', 'Share', icon: NotesIcons.share),
    MenuAction(
      'pin',
      note.pinned ? 'Unpin' : 'Pin',
      icon: note.pinned ? NotesIcons.pinSlash : NotesIcons.pin,
    ),
    MenuAction(
      'lock',
      note.locked ? 'Unlock' : 'Lock',
      icon: note.locked ? CupertinoIcons.lock_open : CupertinoIcons.lock,
    ),
  ];

  Future<void> _setOptions({bool? readOnly, NoteTextSize? textSize}) async {
    final updated = await _scope.store.setNoteOptions(
      widget.noteId,
      readOnly: readOnly,
      textSize: textSize,
    );
    _scope.sync.noteLocalChange();
    final note = _note;
    if (!mounted || updated == null || note == null) return;
    if (updated.readOnly) {
      _editor?.selection = null;
      FocusManager.instance.primaryFocus?.unfocus();
    }
    setState(() {
      _formatOpen = false;
      _note = note.copyWith(
        readOnly: updated.readOnly,
        textSize: updated.textSize,
        updatedAt: updated.updatedAt,
      );
    });
  }

  Future<void> _duplicate() async {
    await _save();
    final copy = await _scope.store.duplicateNote(widget.noteId);
    _scope.sync.noteLocalChange();
    if (copy != null && mounted) await openNote(context, copy.id);
  }

  Future<void> _onMenuChoice(String choice, Note note) async {
    if (!mounted) return;
    switch (choice) {
      case 'share':
        await shareNote(context, _currentNote(), unlocked: true);
      case 'find':
        _openFind();
      case 'options':
        await showNoteOptions(context, note: note, onChanged: _setOptions);
      case 'duplicate':
        await _duplicate();
      case 'pin':
        await togglePin(context, note);
        final updated = await _scope.store.note(note.id);
        if (mounted && updated != null) setState(() => _note = updated);
      case 'lock':
        await (note.locked ? _removeLock() : _lockNote());
      case 'uncheck':
        await _rewriteDocument(uncheckAll);
      case 'sortChecked':
        await _rewriteDocument(moveCheckedToBottom);
      case 'move':
        await moveNoteToFolder(context, note);
      case 'markdown':
        await copyNoteAsMarkdown(context, _currentNote());
      case 'delete':
        await _save();
        if (!mounted) return;
        await trashNote(context, note);
        if (mounted) Navigator.of(context).maybePop();
    }
  }
}

bool _hasBlock(Map<String, Object?> document, Set<String> types) {
  bool visit(Object? node) {
    if (node is! Map) return false;
    if (types.contains(node['type'])) return true;
    final children = node['children'];
    return children is List && children.any(visit);
  }

  return visit(document['document']);
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.editing,
    required this.editor,
    required this.onBack,
    required this.menuActions,
    required this.headerActions,
    required this.onMenuChoice,
    required this.onShare,
    required this.onDone,
  });

  final bool editing;
  final EditorState editor;
  final VoidCallback onBack;
  final List<MenuAction<String>> menuActions;
  final List<MenuAction<String>> headerActions;
  final ValueChanged<String> onMenuChoice;
  final ValueChanged<ShareFormat> onShare;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final undo = editor.undoManager;
    return Row(
      children: [
        GlassIconButton(icon: NotesIcons.back, label: 'Back', onPressed: onBack),
        const Spacer(),
        GlassButtonGroup(
          children: [
            if (editing) ...[
              BarIcon(
                icon: NotesIcons.undo,
                label: 'Undo',
                onPressed: undo.undoStack.isEmpty ? null : undo.undo,
              ),
              BarIcon(
                icon: NotesIcons.redo,
                label: 'Redo',
                onPressed: undo.redoStack.isEmpty ? null : undo.redo,
              ),
            ],
            // Share As grows out of the share button, like the More menu.
            ActionMenu<ShareFormat>(
              actions: shareFormats,
              onSelected: onShare,
              builder: (context, open) =>
                  BarIcon(icon: NotesIcons.share, label: 'Share', onPressed: open),
            ),
            ActionMenu<String>(
              actions: menuActions,
              header: headerActions,
              onSelected: onMenuChoice,
              builder: (context, open) =>
                  BarIcon(icon: NotesIcons.more, label: 'More', onPressed: open),
            ),
          ],
        ),
        if (editing) ...[
          const SizedBox(width: 8),
          GlassIconButton(icon: NotesIcons.done, label: 'Done', onPressed: onDone, filled: true),
        ],
      ],
    );
  }
}

class _DateLine extends StatelessWidget {
  const _DateLine({
    required this.text,
    required this.top,
    required this.colors,
    required this.readOnly,
  });

  final String text;
  final bool readOnly;
  final double top;
  final NotesColors colors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 6),
      child: Column(
        children: [
          Text(text, style: NotesText.footnote.copyWith(color: colors.secondaryLabel)),
          if (readOnly)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(CupertinoIcons.pencil_slash, size: 13, color: colors.secondaryLabel),
                  const SizedBox(width: 4),
                  Text(
                    'Read Only',
                    style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TopFade extends StatelessWidget {
  const _TopFade({required this.height, required this.color});

  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color, color.withValues(alpha: 0.85), color.withValues(alpha: 0)],
              stops: const [0, 0.65, 1],
            ),
          ),
        ),
      ),
    );
  }
}

/// What a locked note shows until the password is entered.
class _LockedView extends StatelessWidget {
  const _LockedView({required this.onBack, required this.onView});

  final VoidCallback onBack;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final media = MediaQuery.of(context);
    return Stack(
      children: [
        Positioned(
          top: media.padding.top + 8,
          left: NotesMetrics.gutter,
          child: GlassIconButton(icon: NotesIcons.back, label: 'Back', onPressed: onBack),
        ),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(CupertinoIcons.lock_fill, size: 44, color: colors.secondaryLabel),
              const SizedBox(height: 14),
              Text('This note is locked.', style: NotesText.headline.copyWith(color: colors.label)),
              const SizedBox(height: 4),
              CupertinoButton(
                onPressed: onView,
                child: Text('View Note', style: NotesText.body.copyWith(color: colors.accent)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
