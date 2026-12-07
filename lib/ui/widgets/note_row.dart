import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../data/note_groups.dart';
import '../../theme/tokens.dart';
import 'glass.dart';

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

/// A note in a list: bold title, then date and preview, then the folder name
/// when the list mixes folders.
class NoteRow extends StatefulWidget {
  const NoteRow({
    super.key,
    required this.note,
    required this.onTap,
    this.onLongPress,
    this.folderName,
    this.leadingActions = const [],
    this.trailingActions = const [],
    this.now,
  });

  final Note note;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? folderName;
  final List<SwipeAction> leadingActions;
  final List<SwipeAction> trailingActions;
  final DateTime? now;

  @override
  State<NoteRow> createState() => _NoteRowState();
}

class _NoteRowState extends State<NoteRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final note = widget.note;
    final now = widget.now ?? DateTime.now();
    final preview = note.preview.isEmpty ? 'No additional text' : note.preview;
    final thumbnail = firstImage(note.document);
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        color: _pressed ? colors.cellPressed : colors.cell,
        padding: const EdgeInsets.fromLTRB(20, 11, 16, 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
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
                          text: '${rowDate(note.updatedAt, now)}  ',
                          style: TextStyle(color: colors.label.withValues(alpha: 0.75)),
                        ),
                        if (note.locked) ...[
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Icon(
                              CupertinoIcons.lock_fill,
                              size: 13,
                              color: colors.secondaryLabel,
                            ),
                          ),
                          const TextSpan(text: ' Locked'),
                        ] else
                          TextSpan(text: preview),
                      ],
                    ),
                    style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (widget.folderName != null) ...[
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(NotesIcons.folder, size: 14, color: colors.secondaryLabel),
                        const SizedBox(width: 4),
                        Text(
                          widget.folderName!,
                          style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (thumbnail != null) ...[
              const SizedBox(width: 12),
              _Thumbnail(noteKey: '${note.id}:${note.updatedAt}', base64: thumbnail),
            ],
          ],
        ),
      ),
    );
    if (widget.leadingActions.isEmpty && widget.trailingActions.isEmpty) return content;
    return Slidable(
      key: ValueKey(note.id),
      groupTag: 'notes',
      startActionPane: _pane(widget.leadingActions),
      endActionPane: _pane(widget.trailingActions),
      child: content,
    );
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
        width: 48,
        height: 48,
        fit: BoxFit.cover,
        cacheWidth: 144,
        gaplessPlayback: true,
      ),
    );
  }
}
