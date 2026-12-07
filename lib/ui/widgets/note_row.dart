import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Material, MaterialType;
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../data/note_groups.dart';
import '../../theme/tokens.dart';
import 'glass.dart';

const _rowHeight = 80.0;

/// One swipe action: a round colored button with a caption, as in iOS 26+.
class SwipeAction {
  const SwipeAction({
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;
}

/// A note in a list: bold title, then time and preview, then the folder.
/// Swipe panes, a long-press menu and a selection circle are all optional.
class NoteRow extends StatefulWidget {
  const NoteRow({
    super.key,
    required this.note,
    required this.onTap,
    this.menuActions = const [],
    this.folderName,
    this.leadingActions = const [],
    this.trailingActions = const [],
    this.selected,
    this.now,
  });

  final Note note;
  final VoidCallback onTap;

  /// The long-press menu entries; none means no long-press menu.
  final List<Widget> menuActions;
  final String? folderName;
  final List<SwipeAction> leadingActions;
  final List<SwipeAction> trailingActions;

  /// Null outside selection mode; otherwise whether this row is picked.
  final bool? selected;
  final DateTime? now;

  @override
  State<NoteRow> createState() => _NoteRowState();
}

class _NoteRowState extends State<NoteRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final selecting = widget.selected != null;
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: _rowHeight,
        color: _pressed ? colors.cellPressed : colors.cell,
        padding: EdgeInsets.fromLTRB(selecting ? 12 : 20, 0, 16, 0),
        child: Row(
          children: [
            if (selecting) ...[
              _SelectCircle(selected: widget.selected!),
              const SizedBox(width: 12),
            ],
            Expanded(child: _text(colors)),
            ..._thumbnail(),
          ],
        ),
      ),
    );
    final menu = widget.menuActions.isEmpty || selecting
        ? content
        : lg.GlassContextMenu(
            longPressDuration: const Duration(milliseconds: 450),
            originSlotColor: colors.groupedBackground,
            previewBorderRadius: 20,
            previewBuilder: (context) => _NotePreview(note: widget.note),
            actions: widget.menuActions,
            child: content,
          );
    if (selecting || (widget.leadingActions.isEmpty && widget.trailingActions.isEmpty)) {
      return menu;
    }
    return Slidable(
      key: ValueKey(widget.note.id),
      groupTag: 'notes',
      startActionPane: _pane(widget.leadingActions),
      endActionPane: _pane(widget.trailingActions),
      child: menu,
    );
  }

  Widget _text(NotesColors colors) {
    final note = widget.note;
    final preview = note.preview.isEmpty ? 'No additional text' : note.preview;
    final secondary = NotesText.subheadline.copyWith(color: colors.secondaryLabel);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          note.title.isEmpty ? 'New Note' : note.title,
          style: NotesText.headline.copyWith(color: colors.label),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${rowDate(note.editedAt, widget.now ?? DateTime.now())}  ',
                style: TextStyle(color: colors.label.withValues(alpha: 0.75)),
              ),
              if (note.locked) ...[
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Icon(CupertinoIcons.lock_fill, size: 13, color: colors.secondaryLabel),
                ),
                const TextSpan(text: ' Locked'),
              ] else
                TextSpan(text: preview),
            ],
          ),
          style: secondary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (widget.folderName != null) ...[
          const SizedBox(height: 2),
          Row(
            children: [
              Icon(NotesIcons.folder, size: 14, color: colors.secondaryLabel),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  widget.folderName!,
                  style: secondary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  List<Widget> _thumbnail() {
    final base64 = firstImage(widget.note.document);
    if (base64 == null) return const [];
    return [
      const SizedBox(width: 12),
      _Thumbnail(noteKey: '${widget.note.id}:${widget.note.updatedAt}', base64: base64),
    ];
  }

  ActionPane? _pane(List<SwipeAction> actions) {
    if (actions.isEmpty) return null;
    return ActionPane(
      motion: const BehindMotion(),
      extentRatio: (actions.length * 72 + 16) / MediaQuery.sizeOf(context).width,
      children: [for (final a in actions) _RoundAction(action: a)],
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({required this.action});

  final SwipeAction action;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Expanded(
      child: GestureDetector(
        onTap: () {
          Slidable.of(context)?.close();
          action.onPressed();
        },
        child: ColoredBox(
          color: colors.groupedBackground,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: action.color, shape: BoxShape.circle),
                child: Icon(action.icon, color: const Color(0xFFFFFFFF), size: 22),
              ),
              const SizedBox(height: 4),
              Text(action.label, style: NotesText.caption.copyWith(color: colors.secondaryLabel)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small rounded photo at the end of a row. Decoded bytes are kept per note
/// version so scrolling does not decode the base64 again.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.noteKey, required this.base64});

  final String noteKey;
  final String base64;

  static final _cache = <String, Uint8List>{};

  Uint8List? _bytes() {
    final cached = _cache[noteKey];
    if (cached != null) return cached;
    try {
      final bytes = base64Decode(base64);
      if (_cache.length > 64) _cache.remove(_cache.keys.first);
      return _cache[noteKey] = bytes;
    } on FormatException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes();
    if (bytes == null) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.memory(
        bytes,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        cacheWidth: 120,
        gaplessPlayback: true,
      ),
    );
  }
}

/// The round check mark at the start of a row in selection mode.
class _SelectCircle extends StatelessWidget {
  const _SelectCircle({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? colors.accent : null,
        border: selected ? null : Border.all(color: colors.tertiaryLabel, width: 1.5),
      ),
      child: selected
          ? const Icon(CupertinoIcons.checkmark_alt, size: 16, color: Color(0xFFFFFFFF))
          : null,
    );
  }
}

/// The lifted card of the long-press menu: the title and the first lines.
class _NotePreview extends StatelessWidget {
  const _NotePreview({required this.note});

  final Note note;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final lines = note.plainText.split('\n');
    final body = note.locked ? 'This note is locked.' : lines.skip(1).join('\n').trim();
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: min(MediaQuery.sizeOf(context).width - 48, 340),
        constraints: const BoxConstraints(maxHeight: 300),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: colors.cell, borderRadius: BorderRadius.circular(20)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              note.title.isEmpty ? 'New Note' : note.title,
              style: NotesText.title3.copyWith(color: colors.label),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (body.isNotEmpty) ...[
              const SizedBox(height: 8),
              Flexible(
                child: Text(
                  body,
                  style: NotesText.body.copyWith(color: colors.label),
                  maxLines: 10,
                  overflow: TextOverflow.fade,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
