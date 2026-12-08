import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart' show Node;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Theme;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../theme/tokens.dart';
import '../note_actions.dart' show showToast;
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import '../folder_editor.dart';
import '../widgets/inset_group.dart';

List<MenuAction<String>> noteOptions(Note note) => [
  if (!note.readOnly) const MenuAction('pageCover', 'Page Cover', icon: CupertinoIcons.photo),
  MenuAction(
    'pageBackground',
    'Page Background',
    icon: CupertinoIcons.circle_lefthalf_fill,
    submenu: [
      for (final background in PageBackground.values)
        MenuAction(
          'background:${background.name}',
          background.label,
          checked: note.pageBackground == background,
        ),
    ],
  ),
  MenuAction(
    'fontAndSize',
    'Font & Size',
    icon: CupertinoIcons.textformat,
    submenu: [
      for (final font in NoteFont.values)
        MenuAction('font:${font.name}', font.label, checked: note.font == font),
      for (final size in NoteTextSize.values)
        MenuAction(
          'size:${size.name}',
          size.label,
          checked: note.textSize == size,
          dividerBefore: size == NoteTextSize.values.first,
        ),
    ],
  ),
  MenuAction('readOnly', 'Read Only', icon: CupertinoIcons.eye, checked: note.readOnly),
];

Color pageBackgroundColor(BuildContext context, PageBackground background) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (background) {
    PageBackground.none => NotesColors.of(context).editorBackground,
    PageBackground.cream => dark ? const Color(0xff29231a) : const Color(0xfffff6df),
    PageBackground.rose => dark ? const Color(0xff2f2026) : const Color(0xffffedf0),
    PageBackground.sage => dark ? const Color(0xff1e2921) : const Color(0xffedf5e9),
    PageBackground.blue => dark ? const Color(0xff1d2732) : const Color(0xffeaf3fc),
  };
}

/// A null record means cancel. A null photo means remove the cover.
Future<({String? photo})?> choosePageCover(BuildContext context, Node root) async {
  final photos = notePhotos(root.toJson()).toSet().toList(growable: false);
  final current = root.attributes[pageCoverAttribute];
  final source = await showActionMenu<String>(
    context,
    title: 'Page Cover',
    actions: [
      if (current != null) const MenuAction('remove', 'Remove Cover', icon: CupertinoIcons.xmark),
      if (photos.isNotEmpty)
        const MenuAction('note', 'Choose from Note', icon: CupertinoIcons.photo_on_rectangle),
      const MenuAction('gallery', 'Choose from Gallery', icon: CupertinoIcons.photo),
    ],
  );
  if (!context.mounted || source == null) return null;
  if (source == 'remove') return (photo: null);
  if (source == 'note') {
    final photo = await Navigator.of(context)
        .push<String>(CupertinoPageRoute(builder: (_) => _CoverPhotos(photos)));
    return photo == null ? null : (photo: photo);
  }
  try {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 80,
    );
    if (picked == null || !context.mounted) return null;
    if (await picked.length() > 1500 * 1024) {
      if (context.mounted) showToast(context, 'Photo is too large');
      return null;
    }
    return (photo: base64Encode(await picked.readAsBytes()));
  } catch (_) {
    if (context.mounted) showToast(context, 'Couldn’t Load Photo');
    return null;
  }
}

class _CoverPhotos extends StatelessWidget {
  const _CoverPhotos(this.photos);

  final List<String> photos;

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: NotesColors.of(context).groupedBackground,
    navigationBar: const CupertinoNavigationBar(middle: Text('Choose a Photo')),
    child: SafeArea(
      child: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 140,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: photos.length,
        itemBuilder: (context, index) => CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(photos[index]),
          child: Semantics(
            label: 'Photo ${index + 1}',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox.expand(child: _CoverImage(photos[index], cacheWidth: 320)),
            ),
          ),
        ),
      ),
    ),
  );
}

class PageCoverHeader extends StatelessWidget {
  const PageCoverHeader({super.key, required this.root});

  final Node root;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: root,
    builder: (context, _) {
      final cover = root.attributes[pageCoverAttribute];
      if (cover is! String) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 6, NotesMetrics.gutter, 12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            width: double.infinity,
            height: 144,
            child: _CoverImage(cover, cacheWidth: 1280),
          ),
        ),
      );
    },
  );
}

class _CoverImage extends StatefulWidget {
  const _CoverImage(this.photo, {required this.cacheWidth});

  final String photo;
  final int cacheWidth;

  @override
  State<_CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<_CoverImage> {
  late var _bytes = _decode();

  Uint8List? _decode() {
    try {
      return base64Decode(widget.photo.substring(widget.photo.indexOf(',') + 1));
    } on FormatException {
      return null;
    }
  }

  @override
  void didUpdateWidget(_CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photo != widget.photo) _bytes = _decode();
  }

  @override
  Widget build(BuildContext context) {
    const fallback = Center(child: Icon(CupertinoIcons.photo));
    final bytes = _bytes;
    if (bytes == null) return fallback;
    return Image.memory(
      bytes,
      cacheWidth: widget.cacheWidth,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

Future<void> showNoteOverview(BuildContext context, Note note) async {
  final overview = readNoteOverview(note.document);
  final title = readNoteText(note.document).title;
  final stats = [
    ('Words', overview.words),
    ('Characters', overview.characters),
    ('Reading time (min)', overview.readingMinutes),
    ('Open tasks', overview.openTasks),
    ('Completed tasks', overview.completedTasks),
  ];
  final lines = documentLines(note.document)
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty);
  final summary = <String>[];
  for (final line in lines.skip(1)) {
    final sentence = line.split(RegExp(r'(?<=[.!?])\s+')).first;
    final chars = sentence.characters;
    final excerpt = chars.length > 160 ? '${chars.take(159)}…' : sentence;
    if (!summary.contains(excerpt)) summary.add(excerpt);
    if (summary.length == 5) break;
  }
  final shareText = [
    'Note Overview',
    if (title.isNotEmpty) title,
    for (final (label, value) in stats) '$label: $value',
    if (summary.isNotEmpty) 'Summary',
    ...summary,
  ].join('\n');
  await showFolderPage<void>(context, (context) {
    final colors = NotesColors.of(context);
    return FolderPage(
      title: 'Note Overview',
      done: GlassIconButton(
        icon: NotesIcons.share,
        label: 'Share Overview',
        onPressed: () => _shareOverview(context, shareText),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title.isEmpty ? 'New Note' : title,
                style: NotesText.title2.copyWith(color: colors.label),
              ),
              const SizedBox(height: 6),
              Text(
                stats.map((stat) => '${stat.$2} ${stat.$1.toLowerCase()}').join('  ·  '),
                style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
              ),
            ],
          ),
        ),
        if (summary.isNotEmpty)
          InsetGroup(
            header: const SectionHeader(title: 'Summary'),
            separatorIndent: 16,
            children: [
              for (final line in summary)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Text('•  $line', style: NotesText.body.copyWith(color: colors.label)),
                  ),
                ),
            ],
          ),
      ],
    );
  });
}

Future<void> _shareOverview(BuildContext context, String text) async {
  try {
    await SharePlus.instance.share(ShareParams(text: text, subject: 'Note Overview'));
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showToast(context, 'Overview Copied');
  }
}
