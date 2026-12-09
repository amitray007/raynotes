import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:appflowy_editor/appflowy_editor.dart' show Node;
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../app.dart';
import '../../data/blobs/binary_ref.dart';
import '../../data/blobs/binary_resolver.dart';
import '../../data/blobs/blob_store.dart';
import '../../l10n/strings.dart';
import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../theme/tokens.dart';
import '../folder_editor.dart';
import '../note_actions.dart' show showToast;
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import '../widgets/inset_group.dart';
import '../widgets/note_photo_image.dart';

List<MenuAction<String>> noteOptions(
  BuildContext context,
  Note note, {
  required bool hasPhoto,
  required bool canEditDocument,
}) => [
  if (!note.readOnly)
    MenuAction(
      'pageCover',
      context.l10n.pageCover,
      icon: CupertinoIcons.photo,
      enabled: canEditDocument,
    ),
  if (!note.readOnly || !hasPhoto)
    MenuAction(
      'pageBackground',
      context.l10n.pageBackground,
      icon: CupertinoIcons.circle_lefthalf_fill,
      submenu: [
        for (final background in PageBackground.values)
          MenuAction(
            'background:${background.name}',
            background.localizedLabel(context.l10n),
            checked: !hasPhoto && note.pageBackground == background,
            enabled: !hasPhoto || canEditDocument,
          ),
        if (!note.readOnly)
          MenuAction(
            'backgroundPhoto',
            context.l10n.photo,
            icon: CupertinoIcons.photo,
            checked: hasPhoto,
            enabled: canEditDocument,
          ),
      ],
    ),
  MenuAction('fontAndSize', context.l10n.fontAndSize, icon: CupertinoIcons.textformat),
  MenuAction('readOnly', context.l10n.readOnly, icon: CupertinoIcons.eye, checked: note.readOnly),
];

/// A null record means cancel. A null photo means remove the cover.
Future<({String? photo})?> choosePageCover(
  BuildContext context,
  Node root,
  BinaryWriter writeBinary,
) async {
  final photos = notePhotos(root.toJson()).toSet().toList(growable: false);
  final current = root.attributes[pageCoverAttribute];
  final colors = NotesColors.of(context);
  final actions = [
    if (current != null)
      MenuAction('remove', context.l10n.removeCover, icon: CupertinoIcons.xmark, destructive: true),
    if (photos.isNotEmpty)
      MenuAction('note', context.l10n.chooseFromNote, icon: CupertinoIcons.photo_on_rectangle),
    MenuAction('gallery', context.l10n.chooseFromGallery, icon: CupertinoIcons.photo),
    MenuAction('imageUrl', context.l10n.imageLink, icon: CupertinoIcons.link),
    MenuAction('webpage', context.l10n.webpagePreviewImage, icon: CupertinoIcons.globe),
  ];
  final source = await lg.GlassModalSheet.show<String>(
    context: context,
    detents: const {lg.GlassSheetDetent.fitted},
    surfaceStyle: lg.GlassSurfaceStyle.solid,
    expandedColor: colors.groupedBackground,
    expandedDarkColor: colors.groupedBackground,
    padding: EdgeInsets.zero,
    builder: (context) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                GlassIconButton(
                  icon: NotesIcons.close,
                  label: context.l10n.close,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: Text(
                    context.l10n.pageCover,
                    textAlign: TextAlign.center,
                    style: NotesText.headline.copyWith(color: colors.label),
                  ),
                ),
                const SizedBox(width: NotesMetrics.iconButton),
              ],
            ),
          ),
          Flexible(
            child: Builder(
              builder: (context) {
                final sheet = lg.ScrollControllerProvider.of(context)!;
                return ListView(
                  shrinkWrap: true,
                  controller: sheet.controller,
                  physics: sheet.physics,
                  children: [
                    InsetGroup(
                      children: [
                        for (final action in actions)
                          ListRow(
                            title: action.label,
                            icon: action.icon,
                            chevron: false,
                            titleColor: action.destructive ? CupertinoColors.systemRed : null,
                            onTap: () => Navigator.of(context).pop(action.value),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || source == null) return null;
  if (source == 'remove') return (photo: null);
  try {
    if (source == 'note') {
      final photo = await Navigator.of(context)
          .push<String>(CupertinoPageRoute(builder: (_) => _CoverPhotos(photos)));
      if (photo == null) return null;
      return (photo: await _storePhoto(photo, writeBinary));
    }
    if (source == 'imageUrl' || source == 'webpage') {
      final url = await promptForText(
        context,
        title: source == 'webpage' ? context.l10n.webpage : context.l10n.imageLink,
        placeholder: 'https://',
        confirmLabel: context.l10n.useImage,
      );
      if (url == null) return null;
      final bytes = await fetchCoverImage(url, webpage: source == 'webpage');
      return (photo: await writeBinary(bytes));
    }
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 80,
    );
    if (picked == null || !context.mounted) return null;
    if (await picked.length() > 1500 * 1024) {
      if (context.mounted) showToast(context, context.l10n.photoIsTooLarge);
      return null;
    }
    return (photo: await writeBinary(await picked.readAsBytes()));
  } on BlobTooLarge {
    if (context.mounted) showToast(context, context.l10n.photoIsTooLarge);
    return null;
  } catch (_) {
    if (context.mounted) showToast(context, context.l10n.couldntLoadPhoto);
    return null;
  }
}

class _CoverPhotos extends StatelessWidget {
  const _CoverPhotos(this.photos);

  final List<String> photos;

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: NotesColors.of(context).groupedBackground,
    navigationBar: CupertinoNavigationBar(middle: Text(context.l10n.chooseAPhoto)),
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
            label: context.l10n.photoNumber(index + 1),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox.expand(child: NotePhotoImage(photos[index])),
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
      return cover is String ? NoteCoverImage(cover) : const SizedBox.shrink();
    },
  );
}

Future<void> showNoteOverview(BuildContext context, Note note) async {
  final overview = readNoteOverview(note.document);
  final title = readNoteText(note.document).title;
  final stats = [
    (context.l10n.words, overview.words),
    (context.l10n.characters, overview.characters),
    (context.l10n.readingTimeMin, overview.readingMinutes),
    (context.l10n.openTasks, overview.openTasks),
    (context.l10n.completedTasks, overview.completedTasks),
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
    context.l10n.noteOverview,
    if (title.isNotEmpty) title,
    for (final (label, value) in stats) '$label: ${context.decimal(value)}',
    if (summary.isNotEmpty) context.l10n.summary,
    ...summary,
  ].join('\n');
  await showFolderPage<void>(context, (context) {
    final colors = NotesColors.of(context);
    return FolderPage(
      title: context.l10n.noteOverview,
      done: GlassIconButton(
        icon: NotesIcons.share,
        label: context.l10n.shareOverview,
        onPressed: () => _shareOverview(context, shareText),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title.isEmpty ? context.l10n.newNote : title,
                style: NotesText.title2.copyWith(color: colors.label),
              ),
              const SizedBox(height: 6),
              Text(
                stats.map((stat) => '${context.decimal(stat.$2)} ${stat.$1}').join('  ·  '),
                style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
              ),
            ],
          ),
        ),
        if (summary.isNotEmpty)
          InsetGroup(
            header: SectionHeader(title: context.l10n.summary),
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
    await SharePlus.instance.share(ShareParams(text: text, subject: context.l10n.noteOverview));
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showToast(context, context.l10n.overviewCopied);
  }
}

/// Downloads only after the user chooses a URL. The note keeps its own copy.
Future<Uint8List> fetchCoverImage(
  String input, {
  required bool webpage,
  http.Client? client,
}) async {
  final session = client ?? http.Client();
  Future<Uint8List> fetch(Uri url, int limit) async {
    if (!const {'http', 'https'}.contains(url.scheme) || url.host.isEmpty) {
      throw const FormatException('Expected a web address');
    }
    final response = await session.send(http.Request('GET', url));
    if (response.statusCode != 200 || (response.contentLength ?? 0) > limit) {
      throw const FormatException('Could not download cover');
    }
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (buffer.length + chunk.length > limit) throw const FormatException('Cover is too large');
      buffer.add(chunk);
    }
    return buffer.takeBytes();
  }

  Future<Uint8List> download() async {
    var url = Uri.parse(input.trim());
    if (webpage) {
      final body = await fetch(url, 1024 * 1024);
      final document = html.parse(utf8.decode(body, allowMalformed: true));
      final meta =
          document.querySelector('meta[property="og:image"]') ??
          document.querySelector('meta[name="twitter:image"]');
      final image = meta?.attributes['content']?.trim();
      if (image == null || image.isEmpty) throw const FormatException('No preview image');
      final base = document.querySelector('base[href]')?.attributes['href'];
      url = (base == null ? url : url.resolve(base)).resolve(image);
    }
    final bytes = await fetch(url, 1500 * 1024);
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1, targetHeight: 1);
    try {
      final frame = await codec.getNextFrame();
      frame.image.dispose();
    } finally {
      codec.dispose();
    }
    return bytes;
  }

  try {
    return await download().timeout(const Duration(seconds: 20));
  } finally {
    if (client == null) session.close();
  }
}

Future<Map<String, Object?>?> choosePagePhoto(
  BuildContext context,
  Object? current,
  BinaryWriter writeBinary,
) async {
  var photo = current is Map ? Map<String, Object?>.from(current) : <String, Object?>{};
  try {
    if (photo['source'] is! String) {
      final source = await _pickBackground();
      if (source == null) return null;
      photo = {'source': source, 'blur': 0.0, 'darkness': 0.0};
    }
    if (!context.mounted) return null;
    final selected = await Navigator.of(context)
        .push<Map<String, Object?>>(CupertinoPageRoute(builder: (_) => _PhotoSettings(photo)));
    if (selected == null) return null;
    // Save the accepted images once, after the user finishes adjusting the blur.
    for (final key in ['source', 'blurred']) {
      if (selected[key] case final String image) {
        selected[key] = await _storePhoto(image, writeBinary);
      }
    }
    return selected;
  } on BlobTooLarge {
    if (context.mounted) showToast(context, context.l10n.photoIsTooLarge);
    return null;
  } catch (_) {
    if (context.mounted) showToast(context, context.l10n.couldntLoadPhoto);
    return null;
  }
}

Future<String> _storePhoto(String photo, BinaryWriter writeBinary) async {
  final bytes = blobWritesEnabled ? BinaryRef.parse(photo)?.inlineBytes : null;
  if (bytes == null) return photo;
  final stored = await writeBinary(bytes);
  return BinaryRef.idOf(stored) == null ? photo : stored;
}

Future<String?> _pickBackground() async {
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 1024,
    maxHeight: 1024,
    imageQuality: 75,
  );
  if (picked == null) return null;
  if (await picked.length() > 1500 * 1024) throw const FormatException('Photo is too large');
  return base64Encode(await picked.readAsBytes());
}

/// Render once when a slider is released. Normal editor frames only draw the saved image.
Future<String> _blurBackground(String source, double blur, BinaryResolver binaries) async {
  final bytes = await binaries.loadBinary(source);
  if (bytes == null) throw const FormatException('Background photo is unavailable');
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final scale = math.min(1.0, 640 / math.max(width, height));
      return ui.TargetImageSize(
        width: math.max(1, (width * scale).round()),
        height: math.max(1, (height * scale).round()),
      );
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: ui.TileMode.clamp,
        );
      canvas.drawImage(image, Offset.zero, paint);
      final picture = recorder.endRecording();
      try {
        final blurred = await picture.toImage(image.width, image.height);
        try {
          final encoded = (await blurred.toByteData(format: ui.ImageByteFormat.png))!;
          return base64Encode(
            encoded.buffer.asUint8List(encoded.offsetInBytes, encoded.lengthInBytes),
          );
        } finally {
          blurred.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

class _PhotoSettings extends StatefulWidget {
  const _PhotoSettings(this.photo);
  final Map<String, Object?> photo;
  @override
  State<_PhotoSettings> createState() => _PhotoSettingsState();
}

class _PhotoSettingsState extends State<_PhotoSettings> {
  late String _source = widget.photo['source'] as String;
  late String? _blurred = switch (widget.photo['blurred']) {
    final String image => image,
    _ => null,
  };
  late double _blur = _setting('blur', 20);
  late double _darkness = _setting('darkness', 1);
  bool _working = false;

  double _setting(String key, double max) {
    final stored = widget.photo[key];
    return stored is num ? stored.toDouble().clamp(0.0, max) : 0.0;
  }

  Map<String, Object?> get _photo => {
    'source': _source,
    'blur': _blur,
    'darkness': _darkness,
    if (_blurred != null) 'blurred': _blurred,
  };

  Future<void> _render({bool replace = false}) async {
    final binaries = AppScope.binariesOf(context);
    setState(() => _working = true);
    try {
      final source = replace ? await _pickBackground() : _source;
      if (source == null) return;
      final rendered = _blur == 0 ? null : await _blurBackground(source, _blur, binaries);
      if (mounted) {
        setState(() {
          _source = source;
          _blurred = rendered;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _blur = 0;
          _blurred = null;
        });
        showToast(context, context.l10n.couldntLoadPhoto);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: NotesColors.of(context).groupedBackground,
    navigationBar: CupertinoNavigationBar(
      middle: Text(context.l10n.pageBackground),
      trailing: CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: _working ? null : () => Navigator.pop(context, _photo),
        child: Text(context.l10n.done),
      ),
    ),
    child: SafeArea(
      child: DefaultTextStyle(
        style: NotesText.body.copyWith(color: NotesColors.of(context).label),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(height: 220, child: PagePhotoImage(_photo)),
            ),
            CupertinoButton(
              onPressed: _working ? null : () => _render(replace: true),
              child: Text(context.l10n.choosePhoto),
            ),
            Text(context.l10n.blur),
            Semantics(
              label: context.l10n.blur,
              child: CupertinoSlider(
                value: _blur,
                max: 20,
                divisions: 20,
                onChanged: _working ? null : (v) => setState(() => _blur = v),
                onChangeEnd: (_) => _render(),
              ),
            ),
            Text(context.l10n.darkness),
            Semantics(
              label: context.l10n.darkness,
              child: CupertinoSlider(
                value: _darkness,
                divisions: 20,
                onChanged: (v) => setState(() => _darkness = v),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
