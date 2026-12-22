import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../l10n/strings.dart';
import '../app.dart';
import '../data/folder_tree.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../theme/tokens.dart';
import 'folder_editor.dart';
import 'folder_move.dart';
import 'note_actions.dart';
import 'notes_screen.dart';
import 'settings/open.dart';
import 'widgets/action_menu.dart';
import 'widgets/back_ends_mode.dart';
import 'widgets/chrome_bar.dart';
import 'widgets/dialogs.dart';
import 'widgets/folder_glyph.dart';
import 'widgets/glass.dart';
import 'widgets/inset_group.dart';
import 'widgets/notes_page.dart';
import 'widgets/route_shown.dart';
import 'widgets/row_press_feedback.dart';

class FoldersScreen extends StatefulWidget {
  const FoldersScreen({super.key, this.initialOverview});

  final FolderOverview? initialOverview;

  @override
  State<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends State<FoldersScreen> with RouteShownState<FoldersScreen> {
  // Cache each stretch of rows as one paint layer while the glass bars move
  // over it. Longer outlines still build in bounded groups as they scroll.
  static const _rootsPerGroup = 4;
  bool _editing = false;
  final _collapsedFolders = <String>{};
  NotesStore? _store;
  late final _initialOutline = widget.initialOverview == null
      ? null
      : _outline(widget.initialOverview!.folders);
  late Stream<({List<_Branch> roots, int deleted})> _folders;
  late Stream<NoteCounts> _notes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store;
    if (identical(store, _store)) return;
    _store = store;
    _folders = store.watchFolders(includeTrash: true).map(_outline);
    _notes = whileShown(store.watchNoteCounts);
  }

  Widget _dim(Widget row) =>
      _editing ? Opacity(opacity: 0.4, child: IgnorePointer(child: row)) : row;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final screen = StreamBuilder<({List<_Branch> roots, int deleted})>(
      stream: _folders,
      initialData: _initialOutline,
      builder: (context, folderSnap) => StreamBuilder<NoteCounts>(
        stream: _notes,
        initialData: widget.initialOverview?.counts,
        builder: (context, noteSnap) {
          final roots = folderSnap.data?.roots ?? const <_Branch>[];
          final counts = noteSnap.data;
          final tags = counts?.tags ?? const <String>[];
          final page = NotesPage(
            title: context.l10n.folders,
            showBack: false,
            showDesktopScrollbar: true,
            titleInset: NotesMetrics.gutter,
            titleTopSpacing: 15,
            trailing: [
              GlassIconButton(
                icon: NotesIcons.newFolder,
                label: context.l10n.newFolder,
                showEdge: true,
                onPressed: () => openFolderEditor(context),
              ),
              const SizedBox(width: 12),
              if (_editing)
                GlassIconButton(
                  icon: NotesIcons.done,
                  label: context.l10n.done,
                  filled: true,
                  onPressed: () => setState(() => _editing = false),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 63),
                  child: GlassTextButton(
                    label: context.l10n.edit,
                    onPressed: () => setState(() => _editing = true),
                  ),
                ),
            ],
            slivers: [
              // One account, so the folders need no collapsible header.
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              SliverMainAxisGroup(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: NotesMetrics.gutter),
                    sliver: SliverList.builder(
                      itemCount: (roots.length / _rootsPerGroup).ceil(),
                      itemBuilder: (context, index) {
                        final start = index * _rootsPerGroup;
                        final end = math.min(roots.length, start + _rootsPerGroup);
                        final group = Column(
                          children: [
                            for (var i = start; i < end; i++)
                              _branch(context, roots[i], 0, i == 0, counts),
                          ],
                        );
                        if (start != 0 && end != roots.length) return group;
                        const radius = Radius.circular(NotesMetrics.groupRadius);
                        return ClipRRect(
                          borderRadius: BorderRadius.vertical(
                            top: start == 0 ? radius : Radius.zero,
                            bottom: end == roots.length ? radius : Radius.zero,
                          ),
                          child: group,
                        );
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 28),
                      child: InsetGroup(
                        children: [
                          _dim(
                            ListRow(
                              title: context.l10n.pinned,
                              icon: NotesIcons.pin,
                              value: _editing ? null : context.decimal(counts?.pinned ?? 0),
                              onTap: () => _push(context, const PinnedScope()),
                            ),
                          ),
                          _dim(
                            ListRow(
                              title: context.l10n.recentlyDeleted,
                              icon: NotesIcons.trash,
                              value: _editing
                                  ? null
                                  : context.decimal(
                                      (counts?.trash ?? 0) + (folderSnap.data?.deleted ?? 0),
                                    ),
                              onTap: () => _push(context, const TrashScope()),
                            ),
                          ),
                          _dim(
                            ListRow(
                              title: context.l10n.settings,
                              icon: NotesIcons.settings,
                              onTap: () => openSettings(context),
                            ),
                          ),
                          _dim(
                            ListRow(
                              title: context.l10n.allNotes,
                              icon: NotesIcons.allNotes,
                              value: _editing ? null : context.decimal(counts?.total ?? 0),
                              onTap: () => _push(context, const AllNotesScope()),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (tags.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      NotesMetrics.gutter,
                      0,
                      NotesMetrics.gutter,
                      20,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SectionHeader(title: context.l10n.tags),
                        _TagCloud(
                          tags: tags,
                          onTap: (tag) => _push(context, TagScope(tag)),
                          colors: colors,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
          return kIsWeb
              ? _PrefetchEditorAfterPaint(ready: folderSnap.hasData && counts != null, child: page)
              : page;
        },
      ),
    );
    return BackEndsMode(
      active: _editing,
      onEnd: () => setState(() => _editing = false),
      child: screen,
    );
  }

  void _push(BuildContext context, NotesScope scope) =>
      Navigator.of(context).push(notesRoute(scope));

  Widget _branch(BuildContext context, _Branch branch, int depth, bool first, NoteCounts? counts) {
    final folder = branch.folder;
    final count = counts?.byFolder[folder.id] ?? 0;
    Widget tile(bool collapsed, VoidCallback? toggle) => Stack(
      children: [
        _FolderTile(
          folder: folder,
          depth: depth,
          count: count,
          editing: _editing,
          collapsed: collapsed,
          onToggle: toggle,
          onOpen: () => _push(context, FolderScope(folder)),
          onAction: (action) => _folderAction(
            context,
            folder,
            action,
            count: count,
            hasChildren: branch.children.isNotEmpty,
          ),
        ),
        if (!first) const Positioned(top: 0, left: 56, right: 16, child: InsetDivider()),
      ],
    );
    if (branch.children.isEmpty) {
      return KeyedSubtree(key: ValueKey(folder.id), child: tile(false, null));
    }
    return _FolderBranch(
      key: ValueKey(folder.id),
      id: folder.id,
      collapsed: _collapsedFolders,
      tile: tile,
      children: Column(
        children: [
          for (final child in branch.children) _branch(context, child, depth + 1, false, counts),
        ],
      ),
    );
  }

  void _folderAction(
    BuildContext context,
    Folder folder,
    _FolderAction action, {
    required int count,
    required bool hasChildren,
  }) {
    switch (action) {
      case _FolderAction.edit:
        openFolderEditor(context, folder: folder);
      case _FolderAction.move:
        openMoveFolder(context, folder, count);
      case _FolderAction.delete:
        _delete(context, folder, hasChildren);
    }
  }

  Future<void> _delete(BuildContext context, Folder folder, bool hasChildren) async {
    final scope = AppScope.of(context);
    final ok = await confirmDestructive(
      context,
      title: context.l10n.deleteFolderPrompt,
      message: hasChildren
          ? context.l10n.trashFolderAndSubfoldersMessage
          : context.l10n.trashFolderMessage,
      actionLabel: context.l10n.deleteFolder,
    );
    if (!ok) return;
    await scope.store.removeFolder(folder.id);
    scope.sync.noteLocalChange();
  }
}

class _PrefetchEditorAfterPaint extends SingleChildRenderObjectWidget {
  const _PrefetchEditorAfterPaint({required this.ready, required super.child});

  final bool ready;

  @override
  _RenderPrefetchEditor createRenderObject(BuildContext context) => _RenderPrefetchEditor(ready);

  @override
  void updateRenderObject(BuildContext context, _RenderPrefetchEditor renderObject) {
    renderObject.ready = ready;
  }
}

class _RenderPrefetchEditor extends RenderProxyBox {
  _RenderPrefetchEditor(this._ready);

  bool _ready;
  bool _scheduled = false;

  set ready(bool value) {
    if (_ready == value) return;
    _ready = value;
    if (_ready && !_scheduled) markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    // Folders also builds behind App Lock, where it won't paint until unlocked.
    if (_ready && !_scheduled) {
      _scheduled = true;
      prefetchNoteEditor(whenIdle: true);
    }
  }
}

Duration _duration(BuildContext context) =>
    lg.GlassAccessibilityData.of(context).reduceMotion || MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 280);

class _Branch {
  _Branch(this.folder);
  final Folder folder;
  final children = <_Branch>[];
}

({List<_Branch> roots, int deleted}) _outline(List<Folder> folders) {
  final roots = <_Branch>[];
  final path = <_Branch>[];
  var liveCount = 0;
  for (final (:folder, :depth) in FolderTree(folders).rows()) {
    liveCount++;
    path.length = depth;
    final node = _Branch(folder);
    (path.isEmpty ? roots : path.last.children).add(node);
    path.add(node);
  }
  return (roots: roots, deleted: folders.length - liveCount);
}

class _FolderBranch extends StatefulWidget {
  const _FolderBranch({
    super.key,
    required this.id,
    required this.collapsed,
    required this.tile,
    required this.children,
  });
  final String id;
  final Set<String> collapsed;
  final Widget Function(bool, VoidCallback?) tile;
  final Widget children;
  @override
  State<_FolderBranch> createState() => _FolderBranchState();
}

class _FolderBranchState extends State<_FolderBranch> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    value: widget.collapsed.contains(widget.id) ? 0 : 1,
  );
  late final _reveal = CurvedAnimation(parent: _controller, curve: Curves.easeInOutCubic);
  @override
  void dispose() {
    _reveal.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    _controller.duration = _duration(context);
    setState(() {
      if (widget.collapsed.remove(widget.id)) {
        _controller.forward();
      } else {
        widget.collapsed.add(widget.id);
        _controller.reverse();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final folded = widget.collapsed.contains(id);
    return Column(
      children: [
        widget.tile(folded, _toggle),
        SizeTransition(
          sizeFactor: _reveal,
          alignment: Alignment.bottomCenter,
          child: IgnorePointer(
            ignoring: folded,
            child: ExcludeSemantics(
              excluding: folded,
              child: RepaintBoundary(child: widget.children),
            ),
          ),
        ),
      ],
    );
  }
}

enum _FolderAction { edit, move, delete }

MenuAction<_FolderAction> _edit(BuildContext context) =>
    MenuAction(_FolderAction.edit, context.l10n.editFolder, icon: CupertinoIcons.pencil);
MenuAction<_FolderAction> _move(BuildContext context) =>
    MenuAction(_FolderAction.move, context.l10n.moveFolder, icon: NotesIcons.move);
MenuAction<_FolderAction> _remove(BuildContext context) => MenuAction(
  _FolderAction.delete,
  context.l10n.delete,
  icon: NotesIcons.trash,
  destructive: true,
);

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.folder,
    required this.depth,
    required this.count,
    required this.editing,
    required this.collapsed,
    required this.onToggle,
    required this.onOpen,
    required this.onAction,
  });

  final Folder folder;
  final int depth;
  final int count;
  final bool editing;
  final bool collapsed;
  final VoidCallback? onToggle;
  final VoidCallback onOpen;
  final ValueChanged<_FolderAction> onAction;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final locked = folder.id == defaultFolderId;
    final actions = [_move(context), _edit(context), _remove(context)];
    final row = ListRow(
      title: folder.localizedName(context.l10n),
      value: editing ? null : context.decimal(count),
      indent: folderIndent(depth),
      leading: FolderGlyph(appearance: folder.appearance),
      onTap: editing && !locked ? null : onOpen,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onToggle != null)
            IconButton(
              tooltip: collapsed
                  ? context.l10n.expandFolder(folder.localizedName(context.l10n))
                  : context.l10n.collapseFolder(folder.localizedName(context.l10n)),
              onPressed: onToggle,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              padding: EdgeInsets.zero,
              style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              icon: AnimatedRotation(
                turns: collapsed ? -0.25 : 0,
                duration: _duration(context),
                child: Icon(NotesIcons.chevronDown, size: 15, color: colors.secondaryLabel),
              ),
            ),
          if (editing && !locked)
            ActionMenu<_FolderAction>(
              actions: actions,
              onSelected: onAction,
              builder: (context, open) => IconButton(
                tooltip: context.l10n.folderOptions,
                onPressed: open,
                constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                padding: EdgeInsets.zero,
                style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                icon: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.accent, width: 1.4),
                  ),
                  child: Icon(NotesIcons.more, size: 16, color: colors.accent),
                ),
              ),
            ),
        ],
      ),
    );
    if (editing) {
      return locked ? Opacity(opacity: 0.4, child: IgnorePointer(child: row)) : row;
    }
    final preview = _HidesChromeWhileOpen(
      builder: (onOpened, onDismissed) => lg.GlassContextMenu(
        onOpened: onOpened,
        onDismissed: onDismissed,
        longPressDuration: rowHoldDuration,
        originSlotColor: colors.groupedBackground,
        quality: overlayGlassQuality,
        backdropBlur: 2,
        barrierColor: colors.previewScrim,
        previewBorderRadius: NotesMetrics.groupRadius,
        previewBuilder: (context) => _FolderPreview(folder: folder, count: count),
        actions: locked
            ? [
                lg.GlassContextMenuAction(
                  icon: const Icon(NotesIcons.compose),
                  onPressed: () => createAndOpenNote(context, folderId: folder.id),
                  child: Text(context.l10n.newNote),
                ),
              ]
            : [
                for (final action in actions)
                  lg.GlassContextMenuAction(
                    icon: Icon(action.icon),
                    isDestructive: action.destructive,
                    onPressed: () => onAction(action.value),
                    child: Text(action.label),
                  ),
              ],
        child: row,
      ),
    );
    if (locked) return preview;
    return SwipeRow(
      key: ValueKey('swipe-${folder.id}'),
      endActionPane: ActionPane(
        motion: const BehindMotion(),
        // The pane needs a positive ratio even before the first layout.
        extentRatio: (313 / (MediaQuery.sizeOf(context).width - NotesMetrics.gutter * 2)).clamp(
          0.1,
          0.92,
        ),
        children: [
          const SizedBox(width: 5),
          for (final (action, label, color) in [
            (_edit(context), context.l10n.edit, const Color(0xFFF59626)),
            (_move(context), context.l10n.move, const Color(0xFF787AFF)),
            (_remove(context), context.l10n.delete, const Color(0xFFFF383C)),
          ])
            _Pill(
              label: label,
              icon: action.icon!,
              color: color,
              onTap: () => onAction(action.value),
            ),
          const SizedBox(width: 5),
        ],
      ),
      child: preview,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.icon, required this.color, required this.onTap});

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Center(
        child: Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            onTap: () {
              Slidable.of(context)?.close();
              onTap();
            },
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 5),
              width: double.infinity,
              height: 43,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(22)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 17, color: const Color(0xFFFFFFFF)),
                      const SizedBox(width: 4),
                      Text(
                        label,
                        style: NotesText.footnote.copyWith(color: const Color(0xFFFFFFFF)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderPreview extends StatelessWidget {
  const _FolderPreview({required this.folder, required this.count});

  final Folder folder;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final viewport = MediaQuery.sizeOf(context);
    final safeHeight = viewport.height - MediaQuery.paddingOf(context).vertical;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: (viewport.width - 32).clamp(0.0, 400.0),
        height: (safeHeight - 196).clamp(80.0, 372.0),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        decoration: BoxDecoration(
          color: colors.cell,
          borderRadius: BorderRadius.circular(NotesMetrics.groupRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: FolderGlyph(
                    appearance: FolderAppearance(
                      icon: folder.appearance.icon,
                      emoji: folder.appearance.emoji,
                      color: folder.appearance.color,
                      background: true,
                    ),
                    size: 96,
                  ),
                ),
              ),
            ),
            Text(
              folder.localizedName(context.l10n),
              style: NotesText.subheadline.copyWith(
                color: colors.label,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              count == 0 ? context.l10n.noNotes : context.l10n.noteCount(count),
              style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// The tag chips: three rows at most, then a chip that shows the rest, so a
/// long tag list does not push the page down.
class _TagCloud extends StatefulWidget {
  const _TagCloud({required this.tags, required this.onTap, required this.colors});

  final List<String> tags;
  final ValueChanged<String> onTap;
  final NotesColors colors;

  @override
  State<_TagCloud> createState() => _TagCloudState();
}

class _TagCloudState extends State<_TagCloud> {
  static const _rows = 3;
  static const _spacing = 8.0;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        double width(String label) {
          final painter = TextPainter(
            text: TextSpan(text: label, style: _TagChip.style),
            textDirection: direction,
            textScaler: scaler,
            maxLines: 1,
          )..layout();
          final result = painter.width + 2 * _TagChip.padding;
          painter.dispose();
          return math.min(result, constraints.maxWidth);
        }

        final labels = [for (final tag in widget.tags) '#$tag'];
        final widths = [for (final label in labels) width(label)];
        final fits = _fitting(widths, width(strings.showAllTags), constraints.maxWidth);
        final collapsible = fits < labels.length;
        final shown = collapsible && !_expanded ? fits : labels.length;
        return Wrap(
          spacing: _spacing,
          runSpacing: _spacing,
          children: [
            for (var i = 0; i < shown; i++)
              _TagChip(
                label: labels[i],
                onTap: () => widget.onTap(widget.tags[i]),
                colors: widget.colors,
              ),
            if (collapsible)
              _TagChip(
                label: _expanded ? strings.showFewerTags : strings.showAllTags,
                onTap: () => setState(() => _expanded = !_expanded),
                colors: widget.colors,
                accent: true,
              ),
          ],
        );
      },
    );
  }

  /// How many chips fit in [_rows] rows, keeping room for the Show All chip
  /// when not all of them fit.
  int _fitting(List<double> widths, double more, double max) {
    int count(List<double> items) {
      var row = 1;
      var x = 0.0;
      for (var i = 0; i < items.length; i++) {
        final next = x == 0 ? items[i] : x + _spacing + items[i];
        if (next <= max) {
          x = next;
          continue;
        }
        if (++row > _rows) return i;
        x = items[i];
      }
      return items.length;
    }

    if (count(widths) == widths.length) return widths.length;
    for (var n = widths.length - 1; n > 0; n--) {
      if (count([...widths.take(n), more]) == n + 1) return n;
    }
    return 0;
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({
    required this.label,
    required this.onTap,
    required this.colors,
    this.accent = false,
  });

  static const padding = 14.0;
  static const style = NotesText.subheadline;

  final String label;
  final VoidCallback onTap;
  final NotesColors colors;

  /// The Show All chip, drawn in the accent color.
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: PressScale(
        onPressed: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: padding, vertical: 8),
          decoration: ShapeDecoration(shape: const StadiumBorder(), color: colors.cell),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(color: accent ? colors.accent : colors.label),
          ),
        ),
      ),
    );
  }
}

/// Hides the floating bottom bar while a long-press menu is open, so the
/// scrim covers it, as note rows do.
class _HidesChromeWhileOpen extends StatefulWidget {
  const _HidesChromeWhileOpen({required this.builder});

  final Widget Function(VoidCallback onOpened, VoidCallback onDismissed) builder;

  @override
  State<_HidesChromeWhileOpen> createState() => _HidesChromeWhileOpenState();
}

class _HidesChromeWhileOpenState extends State<_HidesChromeWhileOpen> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => HideChromeBar(
    active: _open,
    child: widget.builder(() => setState(() => _open = true), () => setState(() => _open = false)),
  );
}
