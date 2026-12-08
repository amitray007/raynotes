import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Theme;
import 'package:flutter/services.dart';

import '../../data/models.dart';
import '../../theme/tokens.dart';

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

class NotePhotoImage extends StatefulWidget {
  const NotePhotoImage(this.photo, {super.key});

  final String photo;

  @override
  State<NotePhotoImage> createState() => _NotePhotoImageState();
}

class _NotePhotoImageState extends State<NotePhotoImage> {
  late var _bytes = _decode();

  Uint8List? _decode() {
    try {
      return base64Decode(widget.photo.substring(widget.photo.indexOf(',') + 1));
    } on FormatException {
      return null;
    }
  }

  @override
  void didUpdateWidget(NotePhotoImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photo != widget.photo) _bytes = _decode();
  }

  @override
  Widget build(BuildContext context) {
    const fallback = Center(child: Icon(CupertinoIcons.photo));
    final bytes = _bytes;
    if (bytes == null) return fallback;
    return LayoutBuilder(
      builder: (context, constraints) {
        final ratio = MediaQuery.devicePixelRatioOf(context);
        return Image(
          image: ResizeImage(
            MemoryImage(bytes),
            width: (constraints.maxWidth * ratio).ceil().clamp(1, 1600),
            height: (constraints.maxHeight * ratio).ceil().clamp(1, 1600),
            policy: ResizeImagePolicy.fit,
          ),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
        );
      },
    );
  }
}

class NoteCoverImage extends StatelessWidget {
  const NoteCoverImage(this.photo, {super.key});

  final String photo;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(NotesMetrics.gutter, 6, NotesMetrics.gutter, 12),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(width: double.infinity, height: 144, child: NotePhotoImage(photo)),
    ),
  );
}

class PagePhotoImage extends StatelessWidget {
  const PagePhotoImage(this.photo, {super.key});

  final Map photo;

  @override
  Widget build(BuildContext context) {
    final image = photo['blurred'] ?? photo['source'];
    if (image is! String) return const SizedBox.shrink();
    final value = photo['darkness'];
    final darkness = value is num ? value.toDouble().clamp(0.0, 1.0) : 0.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        NotePhotoImage(image),
        if (darkness > 0) ColoredBox(color: const Color(0xff000000).withValues(alpha: darkness)),
      ],
    );
  }
}
