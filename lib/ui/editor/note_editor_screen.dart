import 'dart:async';
import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../app.dart';
import '../../data/blobs/binary_ref.dart';
import '../../data/blobs/blob_store.dart';
import '../../data/blobs/document_binaries.dart';
import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../data/preferences.dart';
import '../../theme/tokens.dart';
import '../../typo/typo_loader.dart';
import '../../data/note_lock.dart';
import '../../data/store.dart' show LockRecovery, sameEditBase;
import '../folder_editor.dart' show showFolderPage;
import '../lock_ui.dart';
import '../settings/appearance.dart';
import '../settings/lock_pages.dart';
import '../note_actions.dart';
import '../note_sharing.dart';
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import '../widgets/note_photo_image.dart';
import 'attachments.dart';
import 'collapsible.dart';
import 'edit_menu.dart';
import 'editor_commands.dart';
import 'editor_shortcuts.dart';
import 'editor_style.dart';
import 'editor_toolbar.dart';
import 'find_in_note.dart';
import 'math_results.dart';
import 'media_block.dart';
import 'note_options.dart';
import 'links.dart';
import 'table_tools.dart';
import 'editor_surface.dart';
import 'typo_fixes.dart';

const _saveDelay = Duration(milliseconds: 400);

String _editorDate(BuildContext context, int millis) =>
    context.dateFormat('yMMMMd').add_jm().format(DateTime.fromMillisecondsSinceEpoch(millis));

class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({super.key, required this.noteId, this.isNew = false, this.created});

  final String noteId;
  final bool isNew;

  /// Completes once a new note is written; the page opens before that.
  final Future<void>? created;

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> with WidgetsBindingObserver {
  EditorState? _editor;
  Note? _note;
  Note? _editBase;
  StreamSubscription<EditorTransactionValue>? _changes;
  StreamSubscription<Note?>? _stored;
  StreamSubscription<CheckedSort>? _checkedSortChanges;
  CheckedSort _checkedSort = CheckedSort.manual;
  Timer? _saveTimer;
  bool _dirty = false;
  EditorNoteTextCache? _editorTextCache;
  ({Note base, Map<String, Object?> document, NoteKey? key})? _lockedDraft;
  LockRecovery? _quarantinedDraft;
  Future<LockRecovery?>? _draftWrite;
  final _canPop = ValueNotifier(true);
  bool _leaving = false;
  bool _storedDuringWrite = false;
  Future<bool>? _saveInFlight;
  Future<bool>? _draftRecovery;
  Future<bool>? _rewriteInFlight;
  bool _disposing = false;
  int _editRevision = 0;
  CollapsibleBlocks? _folds;
  EditorScrollController? _editorScroll;
  final _editing = ValueNotifier(false);
  final _editedAt = ValueNotifier(0);
  final _attachmentView = ValueNotifier(AttachmentView.large);
  AttachmentCapture _capture = nativeAttachmentCapture;
  StreamSubscription<AttachmentCapture>? _captureChanges;
  final _math = ValueNotifier<MathSuggestion?>(null);
  TypoFixes? _typos;
  StreamSubscription<bool>? _autoCorrectionChanges;
  bool _autoCorrection = false;
  bool _initialized = false;
  ModalRoute<dynamic>? _entrance;
  Completer<void>? _entranceReady;

  /// Set while Find in Note is open.
  FindController? _find;

  /// The key of a locked note while it is open. Saves seal the note with it.
  NoteKey? _key;
  InlineBlobCache? _unlockedBinaries;
  bool _changingLock = false;
  int _lockRevision = 0;
  late AppScope _scope;
  late final void Function() _releaseNoteHold;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (kIsWeb) {
      _captureChanges = watchAttachmentCapture().listen((capture) {
        if (mounted && _capture != capture) setState(() => _capture = capture);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = AppScope.of(context);
    if (!_initialized) {
      _initialized = true;
      _releaseNoteHold = _scope.store.holdNoteForEditing(widget.noteId, blobIds: _heldBlobIds);
      _scope.locker.addListener(_onLockChanged);
      // A new note is empty and can open with its keyboard immediately.
      final route = ModalRoute.of(context);
      if (!widget.isNew &&
          route != null &&
          (route.offstage || route.animation?.isCompleted == false)) {
        _entrance = route;
        _entranceReady = Completer<void>();
        route.animation?.addStatusListener(_openAfterEntrance);
        // Hero layout can temporarily report a completed animation offstage.
        WidgetsBinding.instance.addPostFrameCallback(_finishPaintedEntrance);
      }
      _load();
    }
  }

  void _openAfterEntrance(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    // Keep the editor chrome in sync with the last painted slide frame.
    WidgetsBinding.instance.addPostFrameCallback(_finishPaintedEntrance);
  }

  void _finishPaintedEntrance(Duration _) {
    final route = _entrance;
    if (!mounted || route == null || route.offstage || route.animation?.isCompleted == false) {
      return;
    }
    route.animation?.removeStatusListener(_openAfterEntrance);
    setState(() => _entrance = null);
    _finishEntrance();
  }

  void _finishEntrance() {
    _entranceReady?.complete();
    _entranceReady = null;
  }

  bool _autoSave = true;
  StreamSubscription<bool>? _autoSaveChanges;
  StreamSubscription<int>? _fontChanges;
  int _fontStep = defaultFontStep;

  void _load() {
    if (typoFixesSupported) {
      _autoCorrectionChanges = _scope.store.watchAutoCorrection().listen((enabled) {
        _autoCorrection = enabled;
        _typos?.enabled = enabled;
      });
    }
    _autoSaveChanges = _scope.store.watchAutoSave().listen((enabled) {
      _autoSave = enabled;
      if (!enabled) _saveTimer?.cancel();
      if (enabled && _dirty) _scheduleSave();
    });
    _fontChanges = _scope.store.watchFontStep().listen((step) {
      if (mounted && step != _fontStep) setState(() => _fontStep = step);
    });
    _checkedSortChanges = _scope.store.watchCheckedSort().listen((value) => _checkedSort = value);
    final store = _scope.store;
    // A new note opens before its record exists; watch it once it does.
    _stored = Stream.fromFuture(widget.created ?? Future<void>.value())
        .asyncExpand((_) => store.watchNote(widget.noteId))
        .asyncMap((note) async {
          if (_note == null) {
            await _openInitialNote(note);
          } else {
            await _onStoredNote(note);
          }
        })
        .listen(
          (_) {},
          onError: (Object error) {
            debugPrint('Raynotes: couldn’t open note ${widget.noteId}: $error');
            if (mounted) Navigator.of(context).maybePop();
          },
        );
  }

  Future<void> _openInitialNote(Note? note) async {
    if (!mounted) return;
    if (note == null || !note.visible) {
      Navigator.of(context).maybePop();
      return;
    }
    if (note.locked) {
      await _openLocked(note);
    } else {
      // Use the same lazy block renderer during the slide and after it.
      final latest = await _scope.store.note(widget.noteId);
      if (!mounted || latest == null || !sameEditBase(latest, note)) return;
      _attach(latest);
    }
    if (!mounted) return;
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
    final envelope = note.lock!;
    var lockRevision = _lockRevision;
    var key = await locker.keyFor(envelope);
    var document = key == null ? null : await locker.open(envelope, key);
    if (document == null && ask && mounted) {
      final password = await askNotesPassword(context);
      if (password == null || !mounted) return;
      key = await locker.unlock(envelope, password, store: _scope.store);
      if (key == null) {
        if (mounted) await showWrongPassword(context);
        return;
      }
      lockRevision = _lockRevision;
      document = await locker.open(envelope, key);
    }
    if (_entranceReady case final ready?) await ready.future;
    if (!mounted) return;
    final latest = await _scope.store.note(widget.noteId);
    if (!mounted || latest == null || !sameEditBase(latest, note)) return;
    if ((_note?.updatedAt ?? 0) > note.updatedAt) return;
    if (document == null || lockRevision != _lockRevision) {
      await _hideLockedEditor(note);
      return;
    }
    if (_lockedDraft != null) {
      if (!await _recoverLockedDraft(ask: ask) || !mounted) return;
      final current = await _scope.store.note(note.id);
      if (!mounted || current == null || !sameEditBase(current, note)) return;
      // Recovery can verify the password in a new session.
      if (lockRevision != _lockRevision) {
        await _openLocked(current);
        return;
      }
    }
    _key = key;
    _attach(note, document: document);
  }

  Future<bool> _recoverLockedDraft({required bool ask}) {
    final pending = _draftRecovery;
    if (pending != null) return pending;
    return _draftRecovery = _persistLockedDraft(ask: ask).whenComplete(() => _draftRecovery = null);
  }

  Future<bool> _persistLockedDraft({required bool ask}) async {
    final draft = _lockedDraft;
    if (draft == null) return true;
    if (ask && !await ensureNotesPassword(context)) return false;
    final quarantine = await _quarantineLockedDraft();
    if (quarantine == null) return false;
    final recovered = await _scope.locker.recoverDraft(_scope.store, quarantine, draft.document);
    if (!recovered) return false;
    _scope.sync.noteLocalChange();
    _lockedDraft = null;
    _quarantinedDraft = null;
    if (mounted && !_disposing) {
      _updateCanPop();
      showToast(context, context.l10n.recoveredNoteSaved);
    }
    return true;
  }

  Future<void> _viewLockedNote() async {
    await _draftWrite;
    if (!mounted) return;
    final latest = await _scope.store.note(widget.noteId);
    if (!mounted) return;
    if (latest != null && latest.visible && latest.locked) {
      await _openLocked(latest, ask: true);
    } else if (await _recoverLockedDraft(ask: true) && mounted) {
      if (latest != null && latest.visible) {
        _attach(latest);
      } else {
        await Navigator.of(context).maybePop();
      }
    }
  }

  void _rememberLockedDraft() {
    final editor = _editor;
    final base = _editBase;
    if (_lockedDraft == null && editor != null && base != null && _dirty) {
      _lockedDraft = (
        base: base,
        document: Map<String, Object?>.from(editor.document.toJson()),
        key: _key,
      );
      _updateCanPop();
    }
  }

  Future<LockRecovery?> _quarantineLockedDraft() async {
    final draft = _lockedDraft;
    if (draft == null) return null;
    if (_quarantinedDraft case final saved?) return saved;
    if (_draftWrite case final pending?) return pending;
    return _draftWrite = _scope.locker
        .quarantineDraft(_scope.store, draft.base, draft.document, draft.key)
        .then<LockRecovery?>((saved) => _quarantinedDraft = saved)
        .catchError((Object _) {
          if (mounted && !_disposing) showToast(context, context.l10n.couldntSaveRecoveryDraft);
          return null;
        })
        .whenComplete(() => _draftWrite = null);
  }

  Future<void> _hideLockedEditor(Note note) async {
    if (_editor == null && _note?.updatedAt == note.updatedAt) return;
    _rememberLockedDraft();
    _saveTimer?.cancel();
    if (_lockedDraft != null && _quarantinedDraft == null) {
      if (mounted && !_disposing) {
        _done();
        setState(() => _note = note);
      }
      if (await _quarantineLockedDraft() == null) return;
    }
    if (!mounted || _disposing) return;
    final wasEditing = _editor != null;
    _dirty = false;
    _detach();
    setState(() {
      _note = note;
      _key = null;
    });
    _updateCanPop();
    if (wasEditing && _lockedDraft != null) showToast(context, context.l10n.recoveryDraftSaved);
  }

  /// Hides an open locked note when the session locks, after saving it.
  void _onLockChanged() {
    _lockRevision++;
    final note = _note;
    if (!mounted || note == null || !note.locked || _editor == null) return;
    if (_scope.locker.isUnlocked) return;
    unawaited(
      Future<void>(() async {
        await _rewriteInFlight;
        await _save();
        if (!mounted || _scope.locker.isUnlocked) return;
        final current = _note;
        if (current != null && current.locked && _editor != null) await _hideLockedEditor(current);
      }),
    );
  }

  /// [document] is the decrypted text of a locked note.
  void _attach(Note note, {Map<String, Object?>? document}) {
    _detach();
    final content = Document.fromJson(Map<String, dynamic>.from(document ?? note.document));
    repairTables(content.root);
    final editor = EditorState(
      document: content,
      minHistoryItemDuration: const Duration(milliseconds: 500),
      encodeImageBytes: _writeEditorBinary,
      acceptImageSize: (size) {
        if (size <= maxBlobBytes) return true;
        if (mounted) showToast(context, context.l10n.photoIsTooLarge);
        return false;
      },
    );
    _folds = CollapsibleBlocks(editor);
    if (typoFixesSupported) {
      _typos = TypoFixes(editor, load: loadTypoChecker)..enabled = _autoCorrection;
    }
    _editorScroll = EditorScrollController(editorState: editor, cacheExtent: 0);
    if (!note.locked) _editorTextCache = EditorNoteTextCache();
    _changes = editor.transactionStream.listen((event) {
      if (event.$1 != TransactionTime.after || event.$2.operations.isEmpty) return;
      _editRevision++;
      _scheduleSave();
      // AppFlowy updates selection after emitting the transaction.
      scheduleMicrotask(() {
        if (identical(_editor, editor)) {
          _updateMath();
          _find?.refresh();
        }
      });
    });
    editor.selectionNotifier.addListener(_updateSelection);
    _editedAt.value = note.editedAt;
    _attachmentView.value = note.attachmentView;
    setState(() {
      _note = note;
      _editBase = note;
      _editor = editor;
      _dirty = false;
    });
    _updateSelection();
  }

  void _detach() {
    _releaseFind();
    _changes?.cancel();
    _typos?.dispose();
    _typos = null;
    _folds?.dispose();
    _folds = null;
    _editorScroll?.dispose();
    _editorScroll = null;
    _editor?.selectionNotifier.removeListener(_updateSelection);
    _editor?.dispose();
    _editor = null;
    _unlockedBinaries = null;
    _editorTextCache = null;
    _math.value = null;
  }

  bool _closedDeleted = false;

  /// Delete and the stored-note listener both see the note go. A second pop
  /// would close the list under the editor.
  void _closeDeleted() {
    if (_closedDeleted) return;
    // With a sheet or menu open, this pop closes that instead of the editor.
    final route = ModalRoute.of(context);
    _closedDeleted = route != null && route.isCurrent && !route.willHandlePopInternally;
    Navigator.of(context).maybePop();
  }

  /// Clear editors can follow remote edits until a local draft needs saving.
  Future<void> _onStoredNote(Note? stored) async {
    final current = _note;
    if (!mounted || current == null) return;
    if (_saveInFlight != null || _rewriteInFlight != null) {
      _storedDuringWrite = true;
      return;
    }
    if (stored == null || !stored.visible) {
      if (_dirty) {
        unawaited(_save());
      } else if (_lockedDraft == null) {
        _closeDeleted();
      }
      return;
    }
    if (sameEditBase(stored, current)) return;
    if (stored.locked && !sameNoteLockKey(stored.lock, current.lock)) {
      await _hideLockedEditor(stored);
      if (mounted && !_disposing && (_lockedDraft == null || _quarantinedDraft != null)) {
        await _openLocked(stored);
      }
      return;
    }
    if (_lockedDraft != null) {
      if (stored.locked) await _hideLockedEditor(stored);
      return;
    }
    if (_sameContent(stored, current)) {
      _applyNoteOptions(stored);
    } else if (_dirty) {
      return;
    } else if (stored.locked) {
      await _openLocked(stored);
    } else {
      _key = null;
      _attach(stored);
    }
  }

  bool _sameContent(Note a, Note b) =>
      a.editedAt == b.editedAt &&
      a.locked == b.locked &&
      (a.locked ? mapEquals(a.lock, b.lock) : jsonEncode(a.document) == jsonEncode(b.document));

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The OS can end the app after it leaves the foreground without disposing
    // this screen, so unsaved edits are written now.
    if (state == AppLifecycleState.resumed) return;
    if (_lockedDraft != null) unawaited(_quarantineLockedDraft());
    _save();
  }

  void _updateSelection() {
    final editor = _editor;
    final editing = editor?.selection != null && _note?.readOnly != true;
    _editing.value = editing;
    _updateMath();
  }

  void _updateMath() {
    final editor = _editor;
    _math.value = _editing.value && editor != null && _note?.mathResults == MathResults.suggest
        ? mathSuggestionAt(editor)
        : null;
  }

  void _updateCanPop() {
    if (!_disposing) {
      _canPop.value =
          !_dirty &&
          (_lockedDraft == null || _quarantinedDraft != null) &&
          _saveInFlight == null &&
          _rewriteInFlight == null;
    }
  }

  void _refreshAfterWrite() {
    if (!_storedDuringWrite || _disposing || _saveInFlight != null || _rewriteInFlight != null) {
      return;
    }
    _storedDuringWrite = false;
    unawaited(_scope.store.note(widget.noteId).then(_onStoredNote));
  }

  void _scheduleSave() {
    _dirty = true;
    _updateCanPop();
    _saveTimer?.cancel();
    if (_autoSave && _rewriteInFlight == null) _saveTimer = Timer(_saveDelay, _save);
  }

  Future<void> _save() async {
    _saveTimer?.cancel();
    final pending = _saveInFlight;
    if (pending != null) await pending;
    final editor = _editor;
    final base = _editBase;
    if (editor == null ||
        base == null ||
        !_dirty ||
        _lockedDraft != null ||
        _rewriteInFlight != null ||
        _disposing) {
      return;
    }
    if (_saveInFlight != null) return _save();
    _dirty = false;
    final write = _persistEditor(editor, base);
    _saveInFlight = write;
    _updateCanPop();
    try {
      await write;
    } finally {
      _saveInFlight = null;
      _updateCanPop();
      _refreshAfterWrite();
    }
  }

  Future<bool> _persistEditor(EditorState editor, Note base) async {
    final document = Map<String, Object?>.from(editor.document.toJson());
    try {
      final updated = await _writeDocument(base, document);
      if (updated == null) return await _handleEditConflict(editor, base, document);
      _scope.sync.noteLocalChange();
      if (identical(editor, _editor)) {
        _note = updated;
        _editBase = updated;
        _editedAt.value = updated.editedAt;
        _lockedDraft = null;
      }
      return true;
    } catch (_) {
      if (identical(editor, _editor)) {
        _dirty = true;
        if (mounted && !_disposing) showToast(context, context.l10n.couldntSaveNote);
      }
      return false;
    }
  }

  Future<bool> _handleEditConflict(
    EditorState editor,
    Note base,
    Map<String, Object?> document,
  ) async {
    var latest = await _scope.store.note(widget.noteId);
    if (identical(editor, _editor) && _dirty) {
      document = Map<String, Object?>.from(editor.document.toJson());
      _dirty = false;
    }
    if (latest != null && latest.visible && !latest.readOnly && _sameContent(latest, base)) {
      final updated = await _writeDocument(latest, document);
      if (updated != null) {
        _scope.sync.noteLocalChange();
        if (mounted && !_disposing && identical(editor, _editor)) {
          _applyNoteOptions(updated);
          _editedAt.value = updated.editedAt;
        }
        return true;
      }
    }
    var recovered = latest?.locked == true || base.locked
        ? null
        : await _scope.store.saveRecoveredDraft(base, document);
    if (recovered == null) {
      latest = await _scope.store.note(widget.noteId);
      _lockedDraft = (base: base, document: document, key: _key);
      if (mounted && !_disposing) {
        await _hideLockedEditor(latest?.locked == true ? latest! : base);
      } else {
        await _quarantineLockedDraft();
      }
      return false;
    }
    _scope.sync.noteLocalChange();
    while (_dirty && mounted && !_disposing && identical(editor, _editor)) {
      _dirty = false;
      final currentDraft = Map<String, Object?>.from(editor.document.toJson());
      final saved = await _scope.store.updateDocument(
        recovered!.id,
        currentDraft,
        expected: recovered,
      );
      if (saved == null) {
        _scheduleSave();
        return true;
      }
      recovered = saved;
      _scope.sync.noteLocalChange();
    }
    if (mounted && !_disposing && identical(editor, _editor)) {
      showToast(context, context.l10n.recoveredNoteSaved);
      if (latest != null && latest.visible) {
        _attach(latest);
      } else {
        _detach();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).maybePop();
        });
      }
    }
    return true;
  }

  Future<Note?> _writeDocument(Note base, Map<String, Object?> document) async {
    if (!base.locked) {
      final cache = _unlockedBinaries;
      final editorCache = _editorTextCache;
      final clear = cache == null
          ? document
          : await extractNoteBlobs(document, _scope.store.binaries, cache: cache);
      return _scope.store.updateDocument(base.id, clear, expected: base, editorCache: editorCache);
    }
    final key = _key;
    if (key == null) return null;
    final saved = await _scope.locker.saveEditedNote(_scope.store, base, document, key);
    if (saved != null && identical(_key, key)) _key = saved.key;
    return saved?.note;
  }

  Future<void> _leaveEditor() async {
    if (_leaving) return;
    _leaving = true;
    try {
      await _rewriteInFlight;
      await _save();
      if (!mounted) return;
      final draft = _lockedDraft;
      if (draft != null && _quarantinedDraft == null) {
        await _hideLockedEditor(_note ?? draft.base);
      }
      if (mounted && !_dirty) {
        await WidgetsBinding.instance.endOfFrame;
        if (mounted && _canPop.value) await Navigator.of(context).maybePop();
      }
    } finally {
      _leaving = false;
    }
  }

  Future<void> _discardEmptyOnExit() async {
    final base = _editBase;
    if (base == null ||
        !widget.isNew ||
        _dirty ||
        _lockedDraft != null ||
        _saveInFlight != null ||
        _rewriteInFlight != null) {
      return;
    }
    if (await _scope.store.discardEmptyNote(base) != null) _scope.sync.noteLocalChange();
  }

  Iterable<String> _heldBlobIds() sync* {
    final document = _editor?.document.toJson() ?? _editBase?.document;
    if (document != null) yield* noteBlobIds(document);
    if (_unlockedBinaries case final cache?) yield* cache.blobIds;
    if (_lockedDraft case final draft?) yield* noteBlobIds(draft.document);
  }

  Future<void> _releaseAfterPendingWrites() async {
    try {
      await _saveInFlight;
      await _rewriteInFlight;
      await _draftWrite;
    } finally {
      _releaseNoteHold();
    }
  }

  @override
  void dispose() {
    _disposing = true;
    unawaited(_releaseAfterPendingWrites());
    WidgetsBinding.instance.removeObserver(this);
    _entrance?.animation?.removeStatusListener(_openAfterEntrance);
    _finishEntrance();
    _scope.locker.removeListener(_onLockChanged);
    _saveTimer?.cancel();
    unawaited(_discardEmptyOnExit());
    _canPop.dispose();
    _stored?.cancel();
    _checkedSortChanges?.cancel();
    _autoSaveChanges?.cancel();
    _autoCorrectionChanges?.cancel();
    _fontChanges?.cancel();
    _captureChanges?.cancel();
    _detach();
    _editedAt.dispose();
    _attachmentView.dispose();
    _editing.dispose();
    _math.dispose();
    super.dispose();
  }

  void _openFind() {
    final editor = _editor;
    if (editor == null || _find != null) return;
    editor.selection = null;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _find = FindController(editor, scroll: _editorScroll));
  }

  void _releaseFind() {
    _find?.dispose();
    _find = null;
  }

  void _closeFind() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(_releaseFind);
  }

  void _done() {
    _editor?.selection = null;
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final editor = _lockedDraft == null ? _editor : null;
    final note = _note;
    // The footer and floating controls read the viewport size and keyboard
    // inset where they are used so those changes don't rebuild the editor.
    final padding = MediaQuery.paddingOf(context);
    final find = _find;
    final scale = effectiveNoteScale(note?.textSize ?? NoteTextSize.standard, _fontStep);
    final background = pageBackgroundColor(context, note?.pageBackground ?? PageBackground.none);
    final page = Scaffold(
      backgroundColor: background,
      resizeToAvoidBottomInset: false,
      body: editor == null && (note?.locked == true || _lockedDraft != null)
          ? _LockedView(onBack: () => Navigator.of(context).maybePop(), onView: _viewLockedNote)
          : Stack(
              children: [
                if (editor != null && note != null)
                  Positioned.fill(
                    child: ListenableBuilder(
                      listenable: editor.document.root,
                      builder: (_, _) {
                        final photo = editor.document.root.attributes[pagePhotoAttribute];
                        return photo is Map ? PagePhotoImage(photo) : const SizedBox.shrink();
                      },
                    ),
                  ),
                if (editor != null && note != null)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: NoteEditMenu(
                        editor: editor,
                        scroll: _editorScroll!.offsetNotifier,
                        enabled: find == null,
                        readOnly: note.readOnly,
                        topInset: padding.top + 64,
                        bottomInset: 66,
                        child: AppFlowyEditor(
                          key: ObjectKey(editor),
                          editorState: editor,
                          editable: !note.readOnly,
                          editorScrollController: _editorScroll,
                          editorStyle: notesEditorStyle(
                            colors,
                            links: notesLinkDecorator(),
                            find: find,
                            typos: _typos,
                            scale: scale,
                            direction: Directionality.of(context),
                            font: note.font,
                            dark: Theme.of(context).brightness == Brightness.dark,
                          ),
                          commandShortcutEvents: notesCommandShortcuts(
                            strings: context.l10n,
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
                            if (note.mathResults == MathResults.insert) insertMathResultEvent,
                            ...standardCharacterShortcutEvents,
                          ],
                          blockComponentBuilders: _blockBuilders(editor, colors),
                          autoScrollTopInset: padding.top + 64,
                          blockWrapper: (context, {required node, required child}) {
                            if (node.type == ImageBlockKeys.type) {
                              child = NotePhoto(view: _attachmentView, node: node, child: child);
                            }
                            if (node.type == TableBlockKeys.type) {
                              child = TableEdges(editor: editor, table: node, child: child);
                            }
                            return _folds!.wrap(context, node: node, child: child);
                          },
                          header: Column(
                            children: [
                              ValueListenableBuilder(
                                valueListenable: _editedAt,
                                builder: (context, date, _) => _DateLine(
                                  text: _editorDate(context, date),
                                  readOnly: note.readOnly,
                                  top: padding.top + 64,
                                  colors: colors,
                                ),
                              ),
                              PageCoverHeader(root: editor.document.root),
                            ],
                          ),
                          footer: Listener(
                            behavior: HitTestBehavior.opaque,
                            // A raw listener: the editor's own gestures clear the
                            // selection on this tap, so the caret is placed after them.
                            onPointerUp: (_) {
                              final before = editor.selection;
                              WidgetsBinding.instance.addPostFrameCallback(
                                (_) => _editAtEnd(before: before),
                              );
                            },
                            child: const _EditorBottomSpace(),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (!widget.isNew && editor == null && _entrance == null)
                  Center(
                    child: Semantics(
                      label: context.l10n.loadingNote,
                      liveRegion: true,
                      child: const CupertinoActivityIndicator(),
                    ),
                  ),
                _TopFade(height: padding.top + 64, color: background),
                Positioned(
                  key: const ValueKey('note-editor-top-bar'),
                  top: padding.top + 8,
                  left: NotesMetrics.gutter,
                  right: NotesMetrics.gutter,
                  child: RepaintBoundary(
                    child: ValueListenableBuilder(
                      valueListenable: _editing,
                      builder: (context, editing, _) => _TopBar(
                        editingEditor: editing && find == null ? editor : null,
                        hasNote: note != null,
                        entrance: _entrance?.animation,
                        onBack: () => Navigator.of(context).maybePop(),
                        menuActions: note == null ? const [] : _menuActions(note),
                        headerActions: note == null ? const [] : _headerActions(note),
                        onMenuChoice: _onMenuChoice,
                        onDone: _done,
                      ),
                    ),
                  ),
                ),
                if (find == null &&
                    editor != null &&
                    note != null &&
                    !note.readOnly &&
                    note.mathResults == MathResults.suggest)
                  Positioned.fill(
                    child: ValueListenableBuilder(
                      valueListenable: _math,
                      builder: (context, suggestion, _) => suggestion == null
                          ? const SizedBox.shrink()
                          : _KeyboardBuilder(
                              builder: (keyboard) => MathSuggestionOverlay(
                                editor: editor,
                                suggestion: suggestion,
                                scrollOffset: _editorScroll!.offsetNotifier,
                                topInset: padding.top + 64,
                                bottomInset: keyboard + 66,
                              ),
                            ),
                    ),
                  ),
                _KeyboardPositioned(
                  left: NotesMetrics.gutter / 2,
                  right: NotesMetrics.gutter / 2,
                  bottom: (keyboard) => keyboard > 0 ? keyboard + 9 : padding.bottom + 12,
                  child: RepaintBoundary(
                    child: find != null && note != null
                        ? FindBar(controller: find, onDone: _closeFind, readOnly: note.readOnly)
                        : ValueListenableBuilder(
                            valueListenable: _editing,
                            builder: (context, editing, _) => editing && editor != null
                                ? KeyboardToolbar(
                                    key: ObjectKey(editor),
                                    editor: editor,
                                    capture: _capture,
                                    onDismiss: _done,
                                    onChecklistAction: _onChecklistAction,
                                    onAttachOpen: () => _attachCaret = editor.selection,
                                    onAttach: (source) =>
                                        _addAttachment(editor, source, caret: _attachCaret),
                                  )
                                : IgnorePointer(
                                    ignoring: note == null || editor == null,
                                    child: IdleToolbar(
                                      editable: note?.readOnly != true,
                                      capture: _capture,
                                      onChecklist: () => _startEditingThen(toggleChecklist),
                                      onAttach: (source) => _addAttachment(editor!, source),
                                      onCompose: () =>
                                          createAndOpenNote(context, folderId: note?.folderId),
                                    ),
                                  ),
                          ),
                  ),
                ),
              ],
            ),
    );
    return ValueListenableBuilder(
      valueListenable: _canPop,
      child: page,
      builder: (_, canPop, child) => PopScope(
        canPop: canPop,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || canPop) return;
          // An anchored menu adds local history to this route. Let Back
          // consume that entry before the dirty-editor exit guard runs.
          if (ModalRoute.of(context)?.willHandlePopInternally == true) {
            Navigator.of(context).pop();
          } else {
            unawaited(_leaveEditor());
          }
        },
        child: child!,
      ),
    );
  }

  // The editor swaps its renderer, and rebuilds every block, whenever the
  // builder map changes, so the map is kept until its inputs change.
  Map<String, BlockComponentBuilder>? _builders;
  Object? _buildersKey;

  Map<String, BlockComponentBuilder> _blockBuilders(EditorState editor, NotesColors colors) {
    final binaries = _scope.binaries;
    final key = (editor, colors, binaries);
    if (_builders == null || _buildersKey != key) {
      _buildersKey = key;
      _builders = notesBlockBuilders(
        colors,
        editor: editor,
        imageProvider: (source, isBase64) =>
            isBase64 || source.startsWith('data:') || source.startsWith(BinaryRef.prefix)
            ? DataUrlImage(source, binaries: binaries)
            : null,
        onChecked: (item) {
          if (_checkedSort == CheckedSort.automatic) sinkCheckedItem(editor, item);
        },
      );
    }
    return _builders!;
  }

  /// The caret when the attach menu opened; the menu may clear the selection.
  Selection? _attachCaret;

  Future<String> _writeEditorBinary(Uint8List bytes) => _scope.binaries.storeBinary(
    bytes,
    inline: _disposing || _note?.locked != false || _changingLock,
  );

  Future<void> _addAttachment(EditorState editor, AttachSource source, {Selection? caret}) =>
      attach(context, editor, source, () {
        if (!identical(_editor, editor) || _note?.readOnly == true) return false;
        if (caret == null) {
          _editAtEnd();
        } else {
          editor.selection = caret;
        }
        return true;
      }, _writeEditorBinary);

  Note _currentNote(Note note) {
    final editor = _editor;
    if (editor == null) return note;
    final document = Map<String, Object?>.from(editor.document.toJson());
    return note.copyWith(document: document);
  }

  /// Places the caret at the end of the note, as a tap below the text does in Notes.
  void _editAtEnd({Selection? before}) {
    final editor = _editor;
    if (editor == null || _note?.readOnly == true || _find != null) return;
    // The last line that shows: lines under a collapsed heading are skipped.
    final nodes = editor.document.root.children;
    final last = nodes.reversed.where((node) => !_folds!.hides(node)).firstOrNull;
    if (last == null) return;
    final end = Selection.collapsed(Position(path: last.path, offset: last.delta?.length ?? 0));
    editor.updateSelectionWithReason(
      end,
      reason: SelectionUpdateReason.uiEvent,
      extraInfo: {openEditMenuKey: before == end},
    );
  }

  Future<void> _startEditingThen(Future<void> Function(EditorState) command) async {
    _editAtEnd();
    final editor = _editor;
    if (editor != null) await command(editor);
  }

  /// Stores a transformed document and reattaches it when that snapshot is current.
  Future<void> _rewriteDocument(Map<String, Object?> Function(Map<String, Object?>) change) async {
    final editor = _editor;
    if (editor == null || _rewriteInFlight != null || _note?.readOnly == true) return;
    _saveTimer?.cancel();
    final rewrite = _persistRewrite(editor, change);
    _rewriteInFlight = rewrite;
    _updateCanPop();
    try {
      await rewrite;
    } finally {
      _rewriteInFlight = null;
      _updateCanPop();
      _refreshAfterWrite();
      if (_dirty && !_disposing) _scheduleSave();
    }
  }

  Future<bool> _persistRewrite(
    EditorState editor,
    Map<String, Object?> Function(Map<String, Object?>) change,
  ) async {
    await _saveInFlight;
    var wrote = false;
    try {
      while (mounted && !_disposing && identical(editor, _editor)) {
        final revision = _editRevision;
        final next = change(Map<String, Object?>.from(editor.document.toJson()));
        final base = _editBase;
        if (base == null) break;
        final updated = await _writeDocument(base, next);
        if (updated == null) return await _handleEditConflict(editor, base, next);
        _editBase = updated;
        wrote = true;
        _scope.sync.noteLocalChange();
        if (revision != _editRevision) continue;
        _dirty = false;
        if (mounted && !_disposing && identical(editor, _editor)) {
          _attach(updated, document: updated.locked ? next : null);
        }
        break;
      }
    } catch (_) {
      if (mounted && !_disposing) showToast(context, context.l10n.couldntUpdateChecklist);
    }
    return wrote;
  }

  Future<void> _onChecklistAction(ChecklistAction action) async {
    final editor = _editor;
    if (editor == null) return;
    switch (action) {
      case ChecklistAction.changeStyle:
        await toggleChecklist(editor);
      case ChecklistAction.uncheckAll:
        await _rewriteDocument(uncheckAll);
      case ChecklistAction.moveChecked:
        await _rewriteDocument(moveCheckedToBottom);
    }
  }

  Future<void> _lockNote() async {
    final configured = await _scope.locker.passwordCheck(_scope.store);
    if (!mounted) return;
    if (configured == null) {
      final ready = await showFolderPage<bool>(
        context,
        (_) => const NoteLockSettings(closeAfterSetup: true),
      );
      if (ready != true || !mounted) return;
    } else if (!await ensureNotesPassword(context) || !mounted) {
      return;
    }
    await _setLock(remove: false);
  }

  Future<void> _setLock({required bool remove}) async {
    await _rewriteInFlight;
    await _save();
    final editor = _editor;
    final note = _note;
    if (!mounted || editor == null || note == null || _saveInFlight != null || _dirty) return;
    _saveTimer?.cancel();
    final wasDirty = _dirty;
    _dirty = false;
    _changingLock = true;
    final write = _persistLock(editor, note, remove: remove);
    _saveInFlight = write;
    _updateCanPop();
    try {
      if (!await write && identical(editor, _editor)) _dirty = _dirty || wasDirty;
    } finally {
      _changingLock = false;
      _saveInFlight = null;
      _updateCanPop();
      _refreshAfterWrite();
    }
  }

  Future<bool> _persistLock(EditorState editor, Note note, {required bool remove}) async {
    try {
      final document = Map<String, Object?>.from(editor.document.toJson());
      final Note? updated;
      final NoteKey? key;
      final cache = remove ? InlineBlobCache() : null;
      if (remove) {
        updated = await _scope.store.removeLock(
          widget.noteId,
          document,
          expected: note,
          blobCache: cache,
        );
        key = null;
      } else {
        final result = await _scope.locker.lockNote(_scope.store, note, document: document);
        updated = result?.note;
        key = result?.key;
      }
      if (updated == null) {
        if (mounted && !_disposing) showToast(context, context.l10n.couldntChangeNoteLockTryAgain);
        return false;
      }
      _key = key;
      _unlockedBinaries = cache;
      _note = updated;
      _editBase = updated;
      _scope.sync.noteLocalChange();
      if (mounted && !_disposing && identical(_editor, editor)) {
        setState(() {});
        _editedAt.value = updated.editedAt;
        if (key != null) showToast(context, context.l10n.noteLocked);
      }
      return true;
    } catch (_) {
      _dirty = true;
      if (mounted && !_disposing) showToast(context, context.l10n.couldntChangeNoteLock);
      return false;
    }
  }

  List<MenuAction<String>> _menuActions(Note note) => [
    MenuAction(
      'find',
      context.l10n.findInNote,
      icon: CupertinoIcons.search,
      enabled: _editor != null,
    ),
    MenuAction('move', context.l10n.moveNote, icon: NotesIcons.move),
    MenuAction('overview', context.l10n.summarize, icon: CupertinoIcons.doc_text),
    MenuAction(
      'options',
      context.l10n.noteOptions,
      icon: CupertinoIcons.slider_horizontal_3,
      submenu: [
        ...noteOptions(
          context,
          note,
          hasPhoto: _editor == null
              ? readPagePhoto(note.document) != null
              : _editor!.document.root.attributes[pagePhotoAttribute] is Map,
          canEditDocument: _editor != null,
        ),
        MenuAction('duplicate', context.l10n.duplicate, icon: CupertinoIcons.square_on_square),
      ],
    ),
    MenuAction(
      'attachment',
      context.l10n.attachmentView,
      icon: CupertinoIcons.photo_on_rectangle,
      subtitle: note.attachmentView.localizedLabel(context.l10n),
      submenu: [
        for (final view in AttachmentView.values.reversed)
          MenuAction(
            'attachment:${view.name}',
            view.localizedLabel(context.l10n),
            checked: note.attachmentView == view,
          ),
      ],
    ),
    MenuAction(
      'math',
      context.l10n.mathResults,
      icon: CupertinoIcons.equal_circle,
      subtitle: note.mathResults.localizedLabel(context.l10n),
      submenu: [
        for (final math in MathResults.values)
          MenuAction(
            'math:${math.name}',
            math.localizedLabel(context.l10n),
            checked: note.mathResults == math,
          ),
      ],
    ),
    MenuAction(
      'delete',
      context.l10n.delete,
      icon: NotesIcons.trash,
      enabled: _editor != null,
      destructive: true,
      dividerBefore: true,
    ),
  ];

  /// The icon row at the top of the menu.
  List<MenuAction<String>> _headerActions(Note note) => [
    if (_capture.camera && !note.readOnly)
      MenuAction(
        'scan',
        context.l10n.scan,
        icon: CupertinoIcons.doc_text_viewfinder,
        enabled: _editor != null,
      )
    else
      MenuAction('share', context.l10n.share, icon: NotesIcons.share),
    MenuAction(
      'pin',
      note.pinned ? context.l10n.unpin : context.l10n.pin,
      icon: note.pinned ? NotesIcons.pinSlash : NotesIcons.pin,
    ),
    MenuAction(
      'lock',
      note.locked ? context.l10n.unlock : context.l10n.lock,
      icon: note.locked ? CupertinoIcons.lock_open : CupertinoIcons.lock,
      enabled: _editor != null,
    ),
  ];

  Future<void> _setOptions({
    bool? readOnly,
    NoteTextSize? textSize,
    NoteFont? font,
    AttachmentView? attachmentView,
    MathResults? mathResults,
    PageBackground? pageBackground,
  }) async {
    await _save();
    final base = _editBase;
    if (!mounted || _dirty || _lockedDraft != null || base == null) return;
    final updated = await _scope.store.setNoteOptions(
      widget.noteId,
      expected: base,
      readOnly: readOnly,
      textSize: textSize,
      font: font,
      attachmentView: attachmentView,
      mathResults: mathResults,
      pageBackground: pageBackground,
    );
    _scope.sync.noteLocalChange();
    if (mounted && updated != null && _note != null) await _onStoredNote(updated);
  }

  void _applyNoteOptions(Note updated) {
    final previous = _note;
    if (updated.readOnly && previous?.readOnly != true) _done();
    _attachmentView.value = updated.attachmentView;
    _editBase = updated;
    setState(() => _note = updated);
    _updateSelection();
    if (previous?.font == updated.font &&
        previous?.textSize == updated.textSize &&
        previous?.readOnly == updated.readOnly) {
      return;
    }
    final editor = _editor;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || editor == null || !identical(editor, _editor)) return;
      void redraw(Node node) {
        if (node.key.currentContext != null) node.notify();
        node.children.forEach(redraw);
      }

      redraw(editor.document.root);
    });
  }

  Future<void> _setPageImage({required bool background, bool clear = false}) async {
    final editor = _editor;
    if (editor == null || _note?.readOnly == true) return;
    final root = editor.document.root;
    final attribute = background ? pagePhotoAttribute : pageCoverAttribute;
    Object? value;
    if (!clear) {
      if (background) {
        value = await choosePagePhoto(context, root.attributes[attribute], _writeEditorBinary);
        if (value == null) return;
      } else {
        final cover = await choosePageCover(context, root, _writeEditorBinary);
        if (cover == null) return;
        value = cover.photo;
      }
    }
    if (!mounted || !identical(editor, _editor) || _note?.readOnly != false) {
      return;
    }
    if (root.attributes[attribute] == value) return;
    final history = editor.undoManager.undoStack;
    if (history.isNonEmpty) history.last.seal();
    await editor.apply(
      editor.transaction
        ..updateNode(root, {attribute: value})
        ..afterSelection = editor.selection,
      skipHistoryDebounce: true,
    );
    await _save();
  }

  Future<void> _duplicate() async {
    await _save();
    final copy = await _scope.store.duplicateNote(widget.noteId);
    _scope.sync.noteLocalChange();
    if (copy != null && mounted) await openNote(context, copy.id);
  }

  Future<void> _showNoteFontSize(Note note) async {
    var font = note.font;
    var size = note.textSize;
    await Navigator.of(context).push<void>(
      CupertinoPageRoute(
        builder: (_) => NoteFontSizePage(
          initialFont: note.font,
          initialSize: note.textSize,
          fontStep: _fontStep,
          onChanged: (newFont, newSize) {
            font = newFont;
            size = newSize;
          },
        ),
      ),
    );
    if (!mounted) return;
    if (font != note.font || size != note.textSize) {
      await _setOptions(
        font: font == note.font ? null : font,
        textSize: size == note.textSize ? null : size,
      );
    }
  }

  Future<void> _onMenuChoice(String choice) async {
    final note = _note;
    if (!mounted || note == null || (_editor == null && note.locked)) return;
    switch (choice) {
      case 'scan':
        final editor = _editor;
        if (editor != null) {
          await _addAttachment(editor, AttachSource.scan, caret: editor.selection);
        }
      case 'share':
        final format = await showActionMenu(
          context,
          title: context.l10n.shareAs,
          actions: _shareActions(context),
        );
        if (format != null && mounted) await _onMenuChoice(format);
      case 'find':
        _openFind();
      case 'overview':
        await showNoteOverview(context, _currentNote(note));
      case 'fontAndSize':
        await _showNoteFontSize(note);
      case 'pageCover':
        await _setPageImage(background: false);
      case 'backgroundPhoto':
        await _setPageImage(background: true);
      case _ when choice.startsWith('background:'):
        if (_editor?.document.root.attributes[pagePhotoAttribute] != null) {
          await _setPageImage(background: true, clear: true);
          if (!mounted || _editor?.document.root.attributes[pagePhotoAttribute] != null) return;
        }
        await _setOptions(pageBackground: PageBackground.values.byName(choice.substring(11)));
      case 'readOnly':
        await _setOptions(readOnly: !note.readOnly);
      case 'duplicate':
        await _duplicate();
      case 'pin':
        await _save();
        if (!mounted || _dirty) return;
        final current = _note;
        if (current != null) await togglePin(context, current);
      case 'lock':
        await (note.locked ? _setLock(remove: true) : _lockNote());
      case 'move':
        await moveNoteToFolder(context, note);
      case 'copyMarkdown':
        await copyNoteAsMarkdown(context, _currentNote(note));
      case 'shareText':
        await shareNoteAs(context, _currentNote(note), ShareFormat.text);
      case 'shareMarkdown':
        await shareNoteAs(context, _currentNote(note), ShareFormat.markdown);
      case 'sharePDF':
        await shareNoteAs(context, _currentNote(note), ShareFormat.pdf);
      case _ when choice.startsWith('attachment:'):
        await _setOptions(attachmentView: AttachmentView.values.byName(choice.substring(11)));
      case _ when choice.startsWith('math:'):
        await _setOptions(mathResults: MathResults.values.byName(choice.substring(5)));
      case 'delete':
        await _save();
        if (!mounted) return;
        await trashNote(context, note);
        if (mounted) _closeDeleted();
    }
  }
}

List<MenuAction<String>> _shareActions(BuildContext context) => [
  MenuAction('shareText', context.l10n.text, icon: CupertinoIcons.textformat),
  MenuAction(
    'shareMarkdown',
    context.l10n.markdown,
    icon: CupertinoIcons.chevron_left_slash_chevron_right,
  ),
  MenuAction('sharePDF', context.l10n.pdf, icon: CupertinoIcons.doc_richtext),
  MenuAction(
    'copyMarkdown',
    context.l10n.copyAsMarkdown,
    icon: CupertinoIcons.doc_on_doc,
    dividerBefore: true,
  ),
];

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.editingEditor,
    required this.hasNote,
    required this.entrance,
    required this.onBack,
    required this.menuActions,
    required this.headerActions,
    required this.onMenuChoice,
    required this.onDone,
  });

  final EditorState? editingEditor;
  final bool hasNote;
  final Animation<double>? entrance;
  final VoidCallback onBack;
  final List<MenuAction<String>> menuActions;
  final List<MenuAction<String>> headerActions;
  final ValueChanged<String> onMenuChoice;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final editor = editingEditor;
    final editing = editor != null;
    final edge = ShapeDecoration(shape: StadiumBorder(side: editorOverlayBorder(context)));
    final buttons = [
      const SizedBox(width: 4),
      if (editor != null) _HistoryButtons(editor: editor),
      EditorActionMenu<String>(
        keepFocus: editing,
        actions: _shareActions(context),
        onSelected: onMenuChoice,
        builder: (context, open) => BarIcon(
          icon: NotesIcons.share,
          label: context.l10n.share,
          onPressed: hasNote ? open : null,
        ),
      ),
      EditorActionMenu<String>(
        keepFocus: editing,
        actions: menuActions,
        header: headerActions,
        onSelected: onMenuChoice,
        builder: (context, open) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 4),
          child: BarIcon(
            icon: NotesIcons.more,
            label: context.l10n.more,
            onPressed: hasNote ? open : null,
          ),
        ),
      ),
    ];
    // Keep the menu mounted when editing starts and avoid blur in the frosted tier.
    final actions = SizedBox(
      height: NotesMetrics.iconButton,
      child: EditorSurface(
        radius: NotesMetrics.iconButton / 2,
        padding: const EdgeInsetsDirectional.only(
          start: 4,
          end: 8,
        ).resolve(Directionality.of(context)),
        child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
      ),
    );
    return Row(
      children: [
        DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: edge,
          child: GlassIconButton(
            icon: NotesIcons.back(context),
            label: context.l10n.back,
            onPressed: onBack,
          ),
        ),
        const Spacer(),
        AnimatedBuilder(
          animation: entrance ?? kAlwaysCompleteAnimation,
          child: actions,
          builder: (context, child) {
            // Match the Cupertino route's slide and give the trailing
            // capsule a short entrance from the same edge of the viewport.
            final progress = entrance?.value ?? 1.0;
            final remaining = 1 - Curves.fastEaseInToSlowEaseOut.transform(progress);
            final width = MediaQuery.sizeOf(context).width;
            final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
            return Transform.translate(
              offset: Offset(direction * (NotesMetrics.iconButton - width) * remaining, 0),
              child: child,
            );
          },
        ),
        if (editing) ...[
          const SizedBox(width: 8),
          GlassIconButton(
            icon: NotesIcons.done,
            label: context.l10n.done,
            onPressed: onDone,
            filled: true,
          ),
        ],
      ],
    );
  }
}

class _HistoryButtons extends StatelessWidget {
  const _HistoryButtons({required this.editor});

  final EditorState editor;

  @override
  Widget build(BuildContext context) {
    final history = editor.undoManager;
    return ValueListenableBuilder(
      valueListenable: history.availability,
      builder: (context, available, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BarIcon(
            icon: NotesIcons.undo,
            label: context.l10n.undo,
            onPressed: available.canUndo ? history.undo : null,
          ),
          BarIcon(
            icon: NotesIcons.redo,
            label: context.l10n.redo,
            onPressed: available.canRedo ? history.redo : null,
          ),
        ],
      ),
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
                  Icon(CupertinoIcons.eye, size: 13, color: colors.secondaryLabel),
                  const SizedBox(width: 4),
                  Text(
                    context.l10n.readOnly,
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
    final padding = MediaQuery.paddingOf(context);
    return Stack(
      children: [
        PositionedDirectional(
          top: padding.top + 8,
          start: NotesMetrics.gutter,
          child: GlassIconButton(
            icon: NotesIcons.back(context),
            label: context.l10n.back,
            onPressed: onBack,
          ),
        ),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(CupertinoIcons.lock_fill, size: 44, color: colors.secondaryLabel),
              const SizedBox(height: 14),
              Text(
                context.l10n.noteIsLocked,
                style: NotesText.headline.copyWith(color: colors.label),
              ),
              const SizedBox(height: 4),
              CupertinoButton(
                onPressed: onView,
                child: Text(
                  context.l10n.viewNote,
                  style: NotesText.body.copyWith(color: colors.accent),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Keeps room to scroll past the end of the note and above the keyboard.
class _EditorBottomSpace extends StatelessWidget {
  const _EditorBottomSpace();

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.viewInsetsOf(context).bottom + 160 + MediaQuery.sizeOf(context).height / 2,
  );
}

/// Rebuilds only [builder] when the keyboard inset changes, which happens on
/// every frame while the keyboard slides.
class _KeyboardBuilder extends StatelessWidget {
  const _KeyboardBuilder({required this.builder});

  final Widget Function(double keyboard) builder;

  @override
  Widget build(BuildContext context) => builder(MediaQuery.viewInsetsOf(context).bottom);
}

/// A [Positioned] whose bottom follows the keyboard without rebuilding the
/// rest of the editor screen.
class _KeyboardPositioned extends StatelessWidget {
  const _KeyboardPositioned({
    required this.left,
    required this.right,
    required this.bottom,
    required this.child,
  });

  final double left;
  final double right;
  final double Function(double keyboard) bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned(
    left: left,
    right: right,
    bottom: bottom(MediaQuery.viewInsetsOf(context).bottom),
    child: child,
  );
}
