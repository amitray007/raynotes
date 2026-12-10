import 'dart:math';

import 'package:appflowy_editor/appflowy_editor.dart' show ReloadableImage;
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Material;
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../../l10n/strings.dart';
import '../../app.dart';
import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../data/note_groups.dart';
import '../../data/store.dart' show isLocalSyncCopy;
import '../../theme/tokens.dart';
import '../note_actions.dart';
import 'chrome_bar.dart';
import 'glass.dart';
import 'inset_group.dart';
import 'note_photo_image.dart';
import 'row_press_feedback.dart';

/// Space above and below the text of a note row.
const _rowPadding = 9.0;

/// The height of a note row at the current text size: two lines, or three
/// when the row names its folder. Apple Notes rows are about 60 points.
double noteRowExtent(BuildContext context, {required bool folderLine}) {
  final scaler = MediaQuery.textScalerOf(context);
  // Each text widget rounds its line height independently.
  double line(TextStyle style) => (scaler.scale(style.fontSize!) * style.height!).ceilToDouble();
  final secondary = line(NotesText.subheadline);
  return 2 * _rowPadding +
      line(NotesText.headline) +
      2 +
      secondary +
      (folderLine ? 2 + secondary : 0);
}

/// A lazy inset card section. Each row keeps its own repaint boundary.
class NoteSliver<T extends NoteListItem> extends StatelessWidget {
  const NoteSliver({
    super.key,
    required this.notes,
    required this.rowBuilder,
    this.folderLine = false,
  });

  final List<T> notes;
  final Widget Function(T note) rowBuilder;

  /// Whether the rows show their folder, which adds a third line.
  final bool folderLine;

  @override
  Widget build(BuildContext context) {
    late final indices = {for (final (index, note) in notes.indexed) note.id: index};
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: NotesMetrics.gutter),
      sliver: SliverFixedExtentList(
        itemExtent: noteRowExtent(context, folderLine: folderLine),
        delegate: SliverChildBuilderDelegate(
          (context, index) => _NoteCard(
            key: ValueKey(notes[index].id),
            first: index == 0,
            last: index == notes.length - 1,
            child: rowBuilder(notes[index]),
          ),
          childCount: notes.length,
          addAutomaticKeepAlives: false,
          findChildIndexCallback: (key) => indices[(key as ValueKey<String>).value],
        ),
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({super.key, required this.first, required this.last, required this.child});

  final bool first;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const radius = Radius.circular(NotesMetrics.groupRadius);
    final card = first
        ? child
        : CustomPaint(
            foregroundPainter: _NoteSeparator(
              NotesColors.of(context).separator,
              1 / MediaQuery.devicePixelRatioOf(context),
            ),
            child: child,
          );
    if (!first && !last) return card;
    return ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: first ? radius : Radius.zero,
        bottom: last ? radius : Radius.zero,
      ),
      child: card,
    );
  }
}

/// A hairline from the row text to 16 points short of the card edge, as in
/// the folder cards.
class _NoteSeparator extends CustomPainter {
  const _NoteSeparator(this.color, this.thickness);

  final Color color;
  final double thickness;

  @override
  void paint(Canvas canvas, Size size) {
    const start = _textInset, end = NotesMetrics.gutter;
    if (size.width <= start + end) return;
    canvas.drawRect(Rect.fromLTRB(start, 0, size.width - end, thickness), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_NoteSeparator oldDelegate) =>
      color != oldDelegate.color || thickness != oldDelegate.thickness;
}

/// Where the row text starts inside its card.
const _textInset = 28.0;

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
    this.highlight = '',
    this.previewNote,
  });

  final NoteListItem note;
  final Note? Function()? previewNote;
  final VoidCallback? onTap;

  /// The long-press menu entries; none means no long-press menu.
  final List<Widget> menuActions;
  final String? folderName;
  final List<SwipeAction> leadingActions;
  final List<SwipeAction> trailingActions;

  /// Null outside selection mode; otherwise whether this row is picked.
  final bool? selected;
  final DateTime? now;
  final String highlight;

  @override
  State<NoteRow> createState() => _NoteRowState();
}

class _NoteRowState extends State<NoteRow> {
  late String? _image = _imageOf(widget.note);
  bool _menuOpen = false;

  @override
  void didUpdateWidget(NoteRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.note, widget.note)) {
      _image = _imageOf(widget.note);
    }
    if (widget.selected != null || widget.menuActions.isEmpty) _menuOpen = false;
  }

  String? _imageOf(NoteListItem note) => switch (note) {
    NoteSummary(:final thumbnail) => thumbnail,
    Note() => note.locked ? null : firstImage(note.document),
  };

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final selecting = widget.selected != null;
    Widget content = RowPressFeedback(
      onTap: widget.onTap,
      builder: (context, pressed, child) => AnimatedContainer(
        duration: pressed ? Duration.zero : const Duration(milliseconds: 150),
        color: pressed ? colors.cellPressed : colors.cell,
        padding: EdgeInsets.fromLTRB(
          selecting ? 16 : _textInset,
          _rowPadding,
          NotesMetrics.gutter,
          _rowPadding,
        ),
        child: child,
      ),
      child: Row(
        children: [
          if (selecting) ...[_SelectCircle(selected: widget.selected!), const SizedBox(width: 26)],
          Expanded(child: _text(colors)),
          ..._thumbnail(),
        ],
      ),
    );
    if (kIsWeb && !selecting && widget.onTap != null) {
      content = MouseRegion(
        opaque: false,
        onEnter: (_) => prefetchNoteEditor(),
        child: Listener(onPointerDown: (_) => prefetchNoteEditor(), child: content),
      );
    }
    final menu = widget.menuActions.isEmpty || selecting
        ? content
        : HideChromeBar(
            active: _menuOpen,
            child: lg.GlassContextMenu(
              longPressDuration: const Duration(milliseconds: 450),
              originSlotColor: colors.groupedBackground,
              barrierColor: colors.previewScrim,
              backdropBlur: 2,
              previewBorderRadius: NotesMetrics.groupRadius,
              onOpened: () => setState(() => _menuOpen = true),
              onDismissed: () => setState(() => _menuOpen = false),
              previewBuilder: (context) {
                final note = widget.note;
                final fullNote = note is Note ? note : widget.previewNote?.call();
                return fullNote == null
                    ? const SizedBox.shrink()
                    : _NotePreview(note: fullNote, actions: widget.menuActions);
              },
              actions: widget.menuActions,
              child: content,
            ),
          );
    if (selecting || (widget.leadingActions.isEmpty && widget.trailingActions.isEmpty)) {
      return menu;
    }
    // A window resize updates the swipe extents without rebuilding the row or its menu.
    return Builder(
      builder: (context) {
        final rowWidth = MediaQuery.sizeOf(context).width - 2 * NotesMetrics.gutter;
        return SwipeRow(
          key: ValueKey(widget.note.id),
          groupTag: 'notes',
          startActionPane: _pane(widget.leadingActions, rowWidth),
          endActionPane: _pane(widget.trailingActions, rowWidth),
          child: menu,
        );
      },
    );
  }

  Widget _text(NotesColors colors) {
    final note = widget.note;
    final preview = note.preview.isEmpty ? context.l10n.noAdditionalText : note.preview;
    final secondary = NotesText.subheadline.copyWith(color: colors.secondaryLabel);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          _title(colors),
          style: NotesText.headline.copyWith(color: colors.label),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Text.rich(
          TextSpan(
            children: [
              if (isLocalSyncCopy(note.id)) TextSpan(text: context.l10n.localCopy),
              TextSpan(
                text:
                    '${rowDate(note.editedAt, widget.now ?? DateTime.now(), strings: context.l10n)}  ',
                style: TextStyle(color: colors.label.withValues(alpha: 0.75)),
              ),
              if (note.locked) ...[
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Icon(CupertinoIcons.lock_fill, size: 13, color: colors.secondaryLabel),
                ),
                TextSpan(text: ' ${context.l10n.lockedNoteStatus}'),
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

  TextSpan _title(NotesColors colors) {
    final title = widget.note.title.isEmpty ? context.l10n.newNote : widget.note.title;
    final query = widget.highlight.toLowerCase();
    if (query.isEmpty) return TextSpan(text: title);
    final folded = title.toLowerCase();
    if (folded.length != title.length) return TextSpan(text: title);
    final start = folded.indexOf(query);
    if (start == -1) return TextSpan(text: title);
    final end = min(title.length, start + query.length);
    return TextSpan(
      children: [
        TextSpan(text: title.substring(0, start)),
        TextSpan(
          text: title.substring(start, end),
          style: TextStyle(backgroundColor: colors.accent, color: const Color(0xFF000000)),
        ),
        TextSpan(text: title.substring(end)),
      ],
    );
  }

  List<Widget> _thumbnail() {
    final photo = _image;
    if (photo == null) return const [];
    return [const SizedBox(width: 12), _Thumbnail(photo: photo)];
  }

  ActionPane? _pane(List<SwipeAction> actions, double rowWidth) {
    if (actions.isEmpty) return null;
    return ActionPane(
      motion: const BehindMotion(),
      extentRatio: ((actions.length * 60 + 10) / rowWidth).clamp(0.1, 0.92),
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
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 48, maxHeight: 48),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: action.color, shape: BoxShape.circle),
                      child: Icon(action.icon, color: const Color(0xFFFFFFFF), size: 22),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                action.label,
                style: NotesText.caption.copyWith(color: colors.secondaryLabel),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small rounded photo at the end of a row. [DataUrlImage] keys the image
/// cache by the photo's content, so scrolling does not decode it again.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.photo});

  final String photo;

  static const _size = 44.0;

  @override
  Widget build(BuildContext context) {
    final decodeSize = (_size * MediaQuery.devicePixelRatioOf(context)).round();
    final source = DataUrlImage(photo, binaries: AppScope.binariesOf(context));
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ReloadableImage.wrap(
        Image(
          image: ResizeImage(
            source,
            width: decodeSize,
            height: decodeSize,
            policy: ResizeImagePolicy.fit,
          ),
          width: _size,
          height: _size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.square(dimension: _size),
          gaplessPlayback: true,
        ),
        source,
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

/// The lifted card paints a bounded excerpt directly from the stored blocks.
class _NotePreview extends StatelessWidget {
  const _NotePreview({required this.note, required this.actions});

  final Note note;
  final List<Widget> actions;

  static const _maxBlocks = 10;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final media = MediaQuery.of(context);
    final height = media.size.height - media.padding.vertical - media.viewInsets.vertical;
    // The platter has 8 dp of padding per edge, a 16 dp gap and 16 dp screen margins.
    final menuHeight = actions.fold(64.0, (sum, action) {
      return sum +
          switch (action) {
            lg.GlassContextMenuAction(:final height) => height,
            PreferredSizeWidget(:final preferredSize) => preferredSize.height,
            _ => 64,
          };
    });
    final blocks = note.locked ? const <Widget>[] : _blocks(context, colors);
    final photo = note.locked ? null : readPagePhoto(note.document);
    final cover = note.locked ? null : readPageCover(note.document);
    return Container(
      width: media.size.width - 2 * NotesMetrics.gutter,
      constraints: BoxConstraints(maxHeight: min(height * 0.55, max(0, height - menuHeight))),
      child: Material(
        color: note.pageBackground == PageBackground.none
            ? colors.cell
            : pageBackgroundColor(context, note.pageBackground),
        child: Stack(
          children: [
            if (photo != null) Positioned.fill(child: PagePhotoImage(photo)),
            SingleChildScrollView(
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (cover != null) _previewPhoto(cover),
                  if (blocks.isEmpty)
                    Text(
                      note.title.isNotEmpty
                          ? note.title
                          : (note.locked ? context.l10n.lockedNote : context.l10n.newNote),
                      style: NotesText.title3.copyWith(color: colors.label),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    )
                  else
                    ...blocks,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewPhoto(Object? photo) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: double.infinity,
        height: 92,
        child: photo is String && photo.length <= 2 * 1024 * 1024
            ? NotePhotoImage(photo)
            : const Center(child: Icon(CupertinoIcons.photo)),
      ),
    ),
  );

  List<Widget> _blocks(BuildContext context, NotesColors colors) {
    final root = note.document['document'];
    if (root is! Map || root['children'] is! List) return const [];
    final blocks = <Widget>[];
    var visited = 0;
    var photos = 0;

    void visit(List<Object?> children, int depth) {
      var number = 0;
      for (final block in children.take(_maxBlocks)) {
        if (blocks.length == _maxBlocks || visited++ >= 24) return;
        if (block is! Map) continue;
        final type = block['type'];
        final data = block['data'];
        number = type == 'numbered_list' ? number + 1 : 0;
        if (type == 'image') {
          blocks.add(_previewPhoto(photos++ < 2 && data is Map ? data['url'] : null));
        } else if (type == 'divider') {
          blocks.add(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Container(height: 1, color: colors.separator),
            ),
          );
        } else if (type == attachmentBlockType) {
          final name = data is Map ? data['name'] : null;
          blocks.add(
            Row(
              children: [
                Icon(CupertinoIcons.paperclip, size: 18, color: colors.secondaryLabel),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    name is String ? name : context.l10n.attachment,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NotesText.footnote.copyWith(color: colors.label),
                  ),
                ),
              ],
            ),
          );
        } else if (data is Map && data['delta'] is List) {
          blocks.add(_line(context, type, data, colors, depth, number));
        }
        final nested = block['children'];
        if (nested is List && depth < 3) visit(nested, depth + 1);
      }
    }

    visit(root['children'] as List, 0);
    return blocks;
  }

  Widget _line(
    BuildContext context,
    Object? type,
    Map data,
    NotesColors colors,
    int depth,
    int number,
  ) {
    final size = note.textSize.scale;
    final heading = type == 'heading' ? data['level'] : null;
    final base = switch (heading) {
      1 => NotesText.title1,
      2 => NotesText.title2,
      3 => NotesText.headline,
      _ => NotesText.body,
    };
    final style = base.copyWith(
      height: 1.35,
      fontFamily: data['monostyled'] == true ? 'monospace' : note.font.family,
      color: type == 'quote' ? colors.secondaryLabel : colors.label,
    );
    final spans = <TextSpan>[];
    var remaining = 512;
    for (final op in (data['delta'] as List).take(64)) {
      if (op is! Map || op['insert'] is! String) continue;
      final text = op['insert'] as String;
      final attrs = op['attributes'];
      final excerpt = text.length <= remaining ? text : '${text.substring(0, remaining)}…';
      spans.add(TextSpan(text: excerpt, style: attrs is Map ? _inline(attrs, colors) : null));
      remaining -= text.length;
      if (remaining <= 0) break;
    }
    final line = Text.rich(
      TextSpan(children: spans.isEmpty ? const [TextSpan(text: ' ')] : spans),
      style: style,
      textScaler: TextScaler.linear(size),
      maxLines: heading == null ? 4 : 2,
      overflow: TextOverflow.ellipsis,
    );
    final marker = switch (type) {
      'todo_list' => Icon(
        data['checked'] == true ? CupertinoIcons.check_mark_circled_solid : CupertinoIcons.circle,
        color: data['checked'] == true ? colors.accent : colors.tertiaryLabel,
        size: 22 * size,
      ),
      'bulleted_list' => Text(data['dashed'] == true ? '–' : '•', style: style),
      'numbered_list' => Text('${context.decimal(number)}.', style: style),
      'quote' => Container(width: 3, height: 22 * size, color: colors.tertiaryLabel),
      _ => null,
    };
    return Padding(
      padding: EdgeInsets.only(
        left: depth * 14,
        top: heading != null && heading != 1 ? 10 : 3,
        bottom: 3,
      ),
      child: marker == null
          ? line
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                marker,
                const SizedBox(width: 10),
                Expanded(child: line),
              ],
            ),
    );
  }

  TextStyle _inline(Map attrs, NotesColors colors) {
    final link = attrs['href'] is String;
    final code = attrs['code'] == true;
    return TextStyle(
      fontWeight: attrs['bold'] == true ? FontWeight.w700 : null,
      fontStyle: attrs['italic'] == true ? FontStyle.italic : null,
      fontFamily: code ? 'monospace' : null,
      color: link ? colors.accent : _storedColor(attrs['font_color']),
      backgroundColor: code ? colors.fill : _storedColor(attrs['bg_color']),
      decoration: TextDecoration.combine([
        if (link || attrs['underline'] == true) TextDecoration.underline,
        if (attrs['strikethrough'] == true) TextDecoration.lineThrough,
      ]),
    );
  }

  Color? _storedColor(Object? value) {
    final argb = value is String ? int.tryParse(value) : null;
    return argb == null ? null : Color(argb);
  }
}
