import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'note_clipboard.dart';

/// Extra selection info for a tap below the text: whether the caret was already
/// where the tap puts it.
const openEditMenuKey = 'openEditMenu';

/// Shows Cut, Copy, Paste and Select All next to the selection, as in Notes.
///
/// The menu opens when a range is selected, and at the caret after a long
/// press or a tap on the caret. It hides while the page scrolls.
class NoteEditMenu extends StatefulWidget {
  const NoteEditMenu({
    super.key,
    required this.editor,
    required this.scroll,
    required this.child,
    this.enabled = true,
    this.readOnly = false,
    this.topInset = 0,
    this.bottomInset = 0,
  });

  final EditorState editor;
  final ValueListenable<double> scroll;
  final Widget child;
  final bool enabled;
  final bool readOnly;

  /// Heights of the bars that cover the page, without the keyboard.
  final double topInset;
  final double bottomInset;

  @override
  State<NoteEditMenu> createState() => _NoteEditMenuState();
}

class _NoteEditMenuState extends State<NoteEditMenu> {
  static const _tapOver = Duration(milliseconds: 200);
  static const _scrollSettle = Duration(milliseconds: 150);
  static const _handleHeight = 12.0;

  final _menu = ContextMenuController();
  Timer? _settle;
  Selection? _last;

  /// One tap can move the selection more than once. A menu that the tap closed
  /// stays closed until the tap is over.
  Timer? _closedByTap;
  int _request = 0;

  EditorState get _editor => widget.editor;

  @override
  void initState() {
    super.initState();
    _editor.selectionNotifier.addListener(_onSelection);
    widget.scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(NoteEditMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editor != widget.editor) {
      oldWidget.editor.selectionNotifier.removeListener(_onSelection);
      _editor.selectionNotifier.addListener(_onSelection);
    }
    if (oldWidget.scroll != widget.scroll) {
      oldWidget.scroll.removeListener(_onScroll);
      widget.scroll.addListener(_onScroll);
    }
    if (!widget.enabled) _hide();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The menu floats above every page, so a new page or sheet closes it.
    if (ModalRoute.of(context)?.isCurrent == false) _hide();
  }

  @override
  void dispose() {
    _hide();
    _closedByTap?.cancel();
    _editor.selectionNotifier.removeListener(_onSelection);
    widget.scroll.removeListener(_onScroll);
    super.dispose();
  }

  void _hide() {
    _request++;
    _settle?.cancel();
    _settle = null;
    _menu.remove();
  }

  void _onSelection() {
    final selection = _editor.selection;
    final reason = _editor.selectionUpdateReason;
    final fromUser =
        reason == SelectionUpdateReason.uiEvent || reason == SelectionUpdateReason.selectAll;
    final previous = _last;
    // The editor can report the same selection again without a touch.
    if (selection != null && selection == previous && !fromUser) return;
    if (_menu.isShown) {
      _closedByTap?.cancel();
      _closedByTap = Timer(_tapOver, () => _closedByTap = null);
    }
    _hide();
    // A tap clears the selection before it places the caret.
    if (selection == null) return;
    _last = selection;
    if (!fromUser) return;
    final info = _editor.selectionExtraInfo;
    final drag = info?[_dragModeKey];
    final dragged = drag != null && !'$drag'.endsWith('.none');
    // The last update of a drag attaches the keyboard again.
    if (dragged && info?[selectionExtraInfoDoNotAttachTextService] != false) return;
    final onCaret = info?[openEditMenuKey] as bool? ?? selection == previous;
    if (!selection.isCollapsed || dragged || (onCaret && _closedByTap == null)) {
      unawaited(_show());
    }
  }

  static const _dragModeKey = 'selection_drag_mode';

  void _onScroll() {
    if (!_menu.isShown && _settle == null) return;
    _hide();
    _settle = Timer(_scrollSettle, () {
      _settle = null;
      unawaited(_show());
    });
  }

  Future<void> _show() async {
    if (kIsWeb || !widget.enabled) return;
    final request = ++_request;
    final selection = _editor.selection;
    var canPaste = false;
    if (!widget.readOnly) {
      try {
        canPaste = await Clipboard.hasStrings();
      } on PlatformException {
        // The menu still offers the other actions.
      }
    }
    // The page can scroll to the selection in this frame.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        request != _request ||
        selection == null ||
        selection != _editor.selection ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final media = MediaQuery.of(context);
    final visible = Rect.fromLTRB(
      0,
      widget.topInset,
      media.size.width,
      media.size.height - media.viewInsets.bottom - widget.bottomInset,
    );
    final rects = _editor
        .selectionRects()
        .where((rect) => rect.bottom > visible.top && rect.top < visible.bottom)
        .toList();
    final items = _items(selection, canPaste);
    if (rects.isEmpty || items.isEmpty) return;
    final first = rects.first;
    final last = rects.last;
    _menu.show(
      context: context,
      contextMenuBuilder: (context) => MediaQuery(
        // Keeps the menu below the top bar.
        data: MediaQuery.of(context)
            .copyWith(padding: media.padding.copyWith(top: widget.topInset)),
        child: CupertinoTextSelectionToolbar(
          anchorAbove: first.topCenter,
          anchorBelow: Offset(last.center.dx, last.bottom + _handleHeight),
          children: [
            for (final item in items)
              CupertinoTextSelectionToolbarButton.buttonItem(buttonItem: item),
          ],
        ),
      ),
    );
  }

  List<ContextMenuButtonItem> _items(Selection selection, bool canPaste) {
    ContextMenuButtonItem item(ContextMenuButtonType type, FutureOr<void> Function() run) =>
        ContextMenuButtonItem(
          type: type,
          onPressed: () {
            _hide();
            run();
          },
        );
    final range = !selection.isCollapsed;
    return [
      if (range && !widget.readOnly) item(ContextMenuButtonType.cut, () => cutSelection(_editor)),
      if (range) item(ContextMenuButtonType.copy, () => copySelection(_editor)),
      if (canPaste) item(ContextMenuButtonType.paste, () => pasteClipboard(_editor)),
      if (!_allSelected(selection))
        item(ContextMenuButtonType.selectAll, () {
          selectAllCommand.execute(_editor);
        }),
    ];
  }

  bool _allSelected(Selection selection) {
    final last = _editor.getLastSelectable();
    if (last == null) return true;
    final range = selection.normalized;
    return range.start == Position(path: [0]) && range.end == last.$2.end(last.$1);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
