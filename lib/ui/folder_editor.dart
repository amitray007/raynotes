import 'package:flutter/cupertino.dart' show CupertinoTextField, OverlayVisibilityMode;
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../l10n/strings.dart';
import '../app.dart';
import '../data/models.dart';
import '../theme/tokens.dart';
import 'folder_emoji.dart';
import 'widgets/chrome_bar.dart';
import 'widgets/dialogs.dart';
import 'widgets/folder_glyph.dart';
import 'widgets/glass.dart';
import 'widgets/inset_group.dart';

typedef _FolderDraft = ({String name, FolderAppearance appearance});

/// Opens the same folder editor for creation, including subfolders, and editing.
Future<Folder?> openFolderEditor(BuildContext context, {Folder? folder, String? parentId}) async {
  final scope = AppScope.of(context);
  final draft = await showFolderPage<_FolderDraft>(context, (_) => _FolderEditor(folder: folder));
  if (draft == null) return null;
  Folder? saved;
  if (folder == null) {
    try {
      saved = await scope.store.createFolder(
        draft.name,
        parentId: parentId,
        appearance: draft.appearance,
      );
    } on StateError {
      // The parent may have disappeared while the editor was open.
    }
  } else if (await scope.store.updateFolder(
    folder.id,
    name: draft.name,
    appearance: draft.appearance,
  )) {
    saved = await scope.store.folder(folder.id);
  }
  if (saved == null) {
    if (context.mounted) {
      await showNotice(context, title: context.l10n.folderUnavailable);
    }
    return null;
  }
  scope.sync.noteLocalChange();
  return saved;
}

Future<T?> showFolderPage<T>(BuildContext context, WidgetBuilder builder) async {
  final colors = NotesColors.of(context);
  final reducedMotion = lg.GlassAccessibilityData.of(context).reduceMotion;
  chromeBar.hide(true);
  try {
    return await lg.GlassModalSheet.show<T>(
      context: context,
      detents: const {lg.GlassSheetDetent.large},
      initialState: lg.GlassSheetState.full,
      fullSize: 0.94,
      surfaceStyle: lg.GlassSurfaceStyle.solid,
      expandedColor: colors.groupedBackground,
      expandedDarkColor: colors.groupedBackground,
      fullTopBorderRadius: 28,
      fullBottomBorderRadius: 0,
      horizontalMargin: 0,
      bottomMargin: 0,
      showDragIndicator: false,
      padding: EdgeInsets.zero,
      sheetAnimationStyle: reducedMotion ? AnimationStyle.noAnimation : null,
      builder: builder,
    );
  } finally {
    chromeBar.hide(false);
  }
}

class FolderPage extends StatelessWidget {
  const FolderPage({
    super.key,
    required this.title,
    required this.children,
    this.trailingSliver,
    this.onBack,
    this.done,
  });

  final String title;
  final List<Widget> children;
  final Widget? trailingSliver;
  final VoidCallback? onBack;
  final Widget? done;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final trailing = trailingSliver;
    const scrollPadding = EdgeInsets.only(top: 14, bottom: 28);
    return Material(
      type: MaterialType.transparency,
      child: lg.GlassScaffold(
        backgroundColor: colors.groupedBackground,
        extendBody: false,
        edgeFade: false,
        appBar: lg.GlassAppBar(
          toolbarHeight: 62,
          padding: const EdgeInsets.symmetric(horizontal: NotesMetrics.gutter),
          title: Text(title, style: NotesText.headline.copyWith(color: colors.label)),
          leading: GlassIconButton(
            icon: onBack == null ? NotesIcons.close : NotesIcons.back(context),
            label: onBack == null ? context.l10n.close : context.l10n.back,
            onPressed: onBack ?? () => Navigator.of(context).pop(),
          ),
          actions: [done ?? const SizedBox(width: NotesMetrics.iconButton)],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: trailing == null
                ? ListView(
                    padding: scrollPadding,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    children: children,
                  )
                : CustomScrollView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    slivers: [
                      SliverPadding(
                        padding: scrollPadding,
                        sliver: SliverMainAxisGroup(
                          slivers: [
                            SliverList.list(children: children),
                            trailing,
                          ],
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

class _FolderEditor extends StatefulWidget {
  const _FolderEditor({required this.folder});

  final Folder? folder;

  @override
  State<_FolderEditor> createState() => _FolderEditorState();
}

class _FolderEditorState extends State<_FolderEditor> {
  late final _name = TextEditingController(text: widget.folder?.name);
  late FolderAppearance _appearance = widget.folder?.appearance ?? const FolderAppearance();
  bool _customizing = false;
  late bool _emojiMode = _appearance.emoji != null;
  int _emojiCategory = 0;
  final _emojiByCategory = <int, List<String>>{};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _customize(bool open) {
    FocusScope.of(context).unfocus();
    setState(() => _customizing = open);
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop<_FolderDraft>((name: name, appearance: _appearance));
  }

  void _setAppearance(FolderAppearance value) => setState(() => _appearance = value);

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return PopScope(
      canPop: !_customizing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _customizing) _customize(false);
      },
      child: FolderPage(
        title: widget.folder == null ? context.l10n.newFolder : context.l10n.editFolder,
        onBack: _customizing ? () => _customize(false) : null,
        done: ValueListenableBuilder(
          valueListenable: _name,
          builder: (context, value, _) {
            if (value.text.trim().isNotEmpty) {
              return GlassIconButton(
                icon: NotesIcons.done,
                label: context.l10n.done,
                filled: true,
                onPressed: _submit,
              );
            }
            final dark = Theme.of(context).brightness == Brightness.dark;
            return IconButton.filled(
              onPressed: null,
              tooltip: context.l10n.done,
              icon: const Icon(NotesIcons.done, size: 22),
              style: IconButton.styleFrom(
                fixedSize: const Size.square(NotesMetrics.iconButton),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                disabledBackgroundColor: dark ? const Color(0xFF505052) : const Color(0xFFD1D1D4),
                disabledForegroundColor: dark ? const Color(0xFF838385) : const Color(0xFF8C8C8C),
              ),
            );
          },
        ),
        children: [
          if (_customizing)
            Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Center(child: FolderGlyph(appearance: _appearance, size: 64)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 0, NotesMetrics.gutter, 16),
            child: CupertinoTextField(
              key: ValueKey(_customizing),
              controller: _name,
              placeholder: context.l10n.name,
              placeholderStyle: NotesText.body.copyWith(color: colors.tertiaryLabel),
              autofocus: widget.folder == null && !_customizing,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              clearButtonMode: OverlayVisibilityMode.editing,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              style: NotesText.body.copyWith(color: colors.label),
              decoration: BoxDecoration(
                color: colors.cell,
                borderRadius: BorderRadius.circular(26),
              ),
            ),
          ),
          if (_customizing)
            ..._customization(colors)
          else
            InsetGroup(
              children: [
                ListRow(
                  title: context.l10n.customize,
                  subtitle: context.l10n.folderCustomizeHint,
                  leading: FolderGlyph(appearance: _appearance),
                  onTap: () => _customize(true),
                ),
              ],
            ),
        ],
      ),
    );
  }

  List<Widget> _customization(NotesColors colors) {
    final appearance = _appearance;
    final tint = folderTint(context, appearance.color);
    final emoji = _emojiMode
        ? _emojiByCategory.putIfAbsent(_emojiCategory, () => folderEmoji[_emojiCategory].split(' '))
        : const <String>[];
    final customized =
        appearance.icon != null ||
        appearance.emoji != null ||
        appearance.color != null ||
        appearance.background;
    return [
      InsetGroup(
        separatorIndent: 16,
        separatorEndIndent: 16,
        children: [
          ListRow(
            title: context.l10n.background,
            chevron: false,
            trailing: lg.GlassSwitch(
              value: appearance.background,
              semanticLabel: context.l10n.background,
              onChanged: (background) => _setAppearance(
                FolderAppearance(
                  icon: appearance.icon,
                  emoji: appearance.emoji,
                  color: appearance.color,
                  background: background,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final swatchesPerRow = constraints.maxWidth >= 320 ? 8 : 4;
                final width = constraints.maxWidth / swatchesPerRow;
                return Wrap(
                  children: [
                    for (final color in FolderColor.values)
                      SizedBox(
                        width: width,
                        child: _ColorSwatch(
                          color: folderTint(context, color),
                          label: color.localizedLabel(context.l10n),
                          selected: color == (appearance.color ?? FolderColor.yellow),
                          onTap: () => _setAppearance(
                            FolderAppearance(
                              icon: appearance.icon,
                              emoji: appearance.emoji,
                              color: color,
                              background: appearance.background,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: NotesMetrics.gutter),
        child: lg.GlassSegmentedControl(
          segments: [
            lg.GlassSegment(label: context.l10n.icon),
            lg.GlassSegment(label: context.l10n.emoji),
          ],
          selectedIndex: _emojiMode ? 1 : 0,
          onSegmentSelected: (index) {
            FocusScope.of(context).unfocus();
            setState(() => _emojiMode = index == 1);
          },
        ),
      ),
      if (_emojiMode)
        Padding(
          padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 12, NotesMetrics.gutter, 0),
          child: Row(
            children: [
              for (final (i, group) in [
                context.l10n.emojiFaces,
                context.l10n.emojiPeople,
                context.l10n.emojiNature,
                context.l10n.emojiFood,
                context.l10n.emojiTravel,
                context.l10n.emojiActivities,
                context.l10n.emojiObjects,
                context.l10n.emojiSymbols,
                context.l10n.emojiFlags,
              ].indexed)
                Expanded(
                  child: IconButton(
                    tooltip: group,
                    isSelected: i == _emojiCategory,
                    onPressed: () => setState(() => _emojiCategory = i),
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      _categoryIcons[i],
                      size: 17,
                      color: i == _emojiCategory ? tint : colors.secondaryLabel,
                    ),
                  ),
                ),
            ],
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 12, NotesMetrics.gutter, 16),
        child: _emojiMode
            ? SizedBox(
                height: 192,
                child: GridView.builder(
                  key: ValueKey(_emojiCategory),
                  primary: false,
                  itemCount: emoji.length,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 46,
                  ),
                  itemBuilder: (context, index) {
                    final value = emoji[index];
                    return Semantics(
                      button: true,
                      selected: value == appearance.emoji,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _setAppearance(
                          FolderAppearance(
                            emoji: value,
                            color: appearance.color,
                            background: appearance.background,
                          ),
                        ),
                        child: Center(child: Text(value, style: const TextStyle(fontSize: 24))),
                      ),
                    );
                  },
                ),
              )
            : SizedBox(
                height: 52,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: folderIcons.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final entry = folderIcons.entries.elementAt(index);
                    return _PickerTile(
                      size: 52,
                      label: entry.value.label(context.l10n),
                      selected:
                          appearance.emoji == null && (appearance.icon ?? 'folder') == entry.key,
                      tint: tint,
                      onTap: () => _setAppearance(
                        FolderAppearance(
                          icon: entry.key,
                          color: appearance.color,
                          background: appearance.background,
                        ),
                      ),
                      child: Icon(entry.value.icon, size: 23, color: tint),
                    );
                  },
                ),
              ),
      ),
      InsetGroup(
        children: [
          ListRow(
            title: context.l10n.restoreDefaults,
            titleColor: customized ? colors.accent : colors.tertiaryLabel,
            chevron: false,
            onTap: !customized
                ? null
                : () => setState(() {
                    _appearance = const FolderAppearance();
                    _emojiMode = false;
                    _emojiCategory = 0;
                  }),
          ),
        ],
      ),
    ];
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cell = NotesColors.of(context).cell;
    return Semantics(
      selected: selected,
      child: IconButton(
        tooltip: label,
        onPressed: onTap,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(44),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            border: selected ? Border.all(color: cell, width: 2) : null,
            boxShadow: [if (selected) BoxShadow(color: color, spreadRadius: 2)],
          ),
          child: selected ? const Icon(NotesIcons.done, size: 17, color: Colors.white) : null,
        ),
      ),
    );
  }
}

class _PickerTile extends StatelessWidget {
  const _PickerTile({
    required this.label,
    required this.selected,
    required this.tint,
    required this.onTap,
    required this.child,
    this.size = 44,
  });

  final String label;
  final bool selected;
  final Color tint;
  final VoidCallback onTap;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: IconButton(
        tooltip: label,
        isSelected: selected,
        style: IconButton.styleFrom(
          fixedSize: Size.square(size),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: NotesColors.of(context).cell,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(12),
            side: selected ? BorderSide(color: tint, width: 2) : BorderSide.none,
          ),
        ),
        onPressed: onTap,
        icon: child,
      ),
    );
  }
}

const _categoryIcons = [
  Icons.sentiment_satisfied_alt,
  Icons.person_outline,
  Icons.pets_outlined,
  Icons.restaurant_outlined,
  Icons.directions_car_outlined,
  Icons.sports_soccer,
  Icons.lightbulb_outline,
  Icons.tag,
  Icons.outlined_flag,
];
