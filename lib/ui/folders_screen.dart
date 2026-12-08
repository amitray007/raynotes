import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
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
import 'settings_screen.dart';
import 'widgets/action_menu.dart';
import 'widgets/dialogs.dart';
import 'widgets/folder_glyph.dart';
import 'widgets/glass.dart';
import 'widgets/inset_group.dart';
import 'widgets/notes_page.dart';

class FoldersScreen extends StatefulWidget {
  const FoldersScreen({super.key});

  @override
  State<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends State<FoldersScreen> {
  // Cache each stretch of rows as one paint layer while the glass bars move
  // over it. Longer outlines still build in bounded groups as they scroll.
  static const _rootsPerGroup = 4;
  final _collapsed = ValueNotifier(false);
  bool _editing = false;
  final _collapsedFolders = <String>{};
  NotesStore? _store;
  late Stream<({List<_Branch> roots, int deleted})> _folders;
  late Stream<NoteCounts> _notes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = AppScope.of(context).store;
    if (identical(store, _store)) return;
    _store = store;
    _folders = store.watchFolders(includeTrash: true).map(_outline);
    _notes = store.watchNoteCounts();
  }

  @override
  void dispose() {
    _collapsed.dispose();
    super.dispose();
  }

  Widget _dim(Widget row) =>
      _editing ? Opacity(opacity: 0.4, child: IgnorePointer(child: row)) : row;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return StreamBuilder<({List<_Branch> roots, int deleted})>(
      stream: _folders,
      builder: (context, folderSnap) => StreamBuilder<NoteCounts>(
        stream: _notes,
        builder: (context, noteSnap) {
          final roots = folderSnap.data?.roots ?? const <_Branch>[];
          final counts = noteSnap.data;
          final tags = counts?.tags ?? const <String>[];
          return NotesPage(
            title: context.l10n.folders,
            showBack: false,
            titleInset: NotesMetrics.gutter,
            titleTopSpacing: 0,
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
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    NotesMetrics.gutter,
                    0,
                    NotesMetrics.gutter,
                    9,
                  ),
                  child: ValueListenableBuilder(
                    valueListenable: _collapsed,
                    builder: (context, collapsed, _) => SectionHeader(
                      title: context.l10n.allFolders,
                      padding: const EdgeInsets.only(right: 16),
                      collapsed: collapsed,
                      onToggle: () => _collapsed.value = !collapsed,
                    ),
                  ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: _collapsed,
                builder: (context, collapsed, child) => TweenAnimationBuilder<double>(
                  tween: Tween(end: collapsed ? 0 : 1),
                  duration: _duration(context),
                  curve: Curves.easeInOutCubic,
                  builder: (context, extent, child) => _RevealSliver(extent: extent, child: child!),
                  child: child,
                ),
                child: SliverMainAxisGroup(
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
                        padding: const EdgeInsets.only(top: 30),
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
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
                                ),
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
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final tag in tags)
                              _TagChip(
                                label: '#$tag',
                                onTap: () => _push(context, TagScope(tag)),
                                colors: colors,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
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

/// Slides the visible cards behind their header. The lazy list keeps its
/// viewport constraints and paint layers throughout the disclosure animation.
class _RevealSliver extends SingleChildRenderObjectWidget {
  const _RevealSliver({required this.extent, required Widget child}) : super(child: child);
  final double extent;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderReveal(extent);
  @override
  void updateRenderObject(BuildContext context, _RenderReveal renderObject) =>
      renderObject.extent = extent;
}

class _RenderReveal extends RenderProxySliver {
  _RenderReveal(this._extent);
  double _extent;
  double _shift = 0;

  set extent(double value) {
    if (value == _extent) return;
    if (_extent == 1 || value == 1) markNeedsSemanticsUpdate();
    _extent = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    if (_extent == 0) {
      geometry = SliverGeometry.zero;
      return;
    }
    super.performLayout();
    if (_extent == 1 || geometry!.scrollOffsetCorrection != null) return;
    final visible = math.min(geometry!.scrollExtent, constraints.remainingPaintExtent);
    final height = visible * _extent;
    _shift = visible - height;
    final paint = calculatePaintOffset(constraints, from: 0, to: height);
    geometry = SliverGeometry(
      scrollExtent: height,
      paintExtent: paint,
      maxPaintExtent: height,
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: height),
      hasVisualOverflow: true,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_extent == 0) return;
    if (_extent == 1) {
      super.paint(context, offset);
    } else {
      context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & Size(constraints.crossAxisExtent, geometry!.paintExtent),
        (context, origin) => super.paint(context, origin - Offset(0, _shift)),
      );
    }
  }

  @override
  bool hitTestChildren(
    SliverHitTestResult result, {
    required double mainAxisPosition,
    required double crossAxisPosition,
  }) =>
      _extent == 1 &&
      super.hitTestChildren(
        result,
        mainAxisPosition: mainAxisPosition,
        crossAxisPosition: crossAxisPosition,
      );

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_extent == 1) super.visitChildrenForSemantics(visitor);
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
    final preview = lg.GlassContextMenu(
      longPressDuration: const Duration(milliseconds: 450),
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
    );
    if (locked) return preview;
    return SwipeRow(
      key: ValueKey('swipe-${folder.id}'),
      endActionPane: ActionPane(
        motion: const BehindMotion(),
        extentRatio: (313 / (MediaQuery.sizeOf(context).width - NotesMetrics.gutter * 2)).clamp(
          0.0,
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

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, required this.onTap, required this.colors});

  final String label;
  final VoidCallback onTap;
  final NotesColors colors;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(color: colors.cell, borderRadius: BorderRadius.circular(18)),
        child: Text(label, style: NotesText.subheadline.copyWith(color: colors.label)),
      ),
    );
  }
}
