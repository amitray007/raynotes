import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:appflowy_editor/appflowy_editor.dart'
    show ImageAvailability, ImageReloads, ReloadableImage;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Theme;
import 'package:flutter/foundation.dart';

import '../../app.dart';
import '../../data/blobs/binary_ref.dart';
import '../../data/blobs/binary_resolver.dart';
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

/// Loads note photos on a cache miss, including photos stored by content hash.
@immutable
class DataUrlImage extends ImageProvider<DataUrlImageKey> implements ImageAvailability {
  const DataUrlImage(this.dataUrl, {this.binaries = const BinaryResolver()});

  final String dataUrl;
  final BinaryResolver binaries;

  @override
  ImageReloads? get reloads {
    final id = BinaryRef.idOf(dataUrl);
    if (id == null) return null;
    final events = binaries.availableBlobs?.call();
    return events == null ? null : (events: events, id: id);
  }

  @override
  Future<DataUrlImageKey> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(DataUrlImageKey(dataUrl));

  @override
  ImageStreamCompleter loadImage(DataUrlImageKey key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1, debugLabel: 'DataUrlImage');

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await binaries.loadBinary(dataUrl);
    if (bytes == null) throw const FormatException('Photo data is unavailable');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) => other is DataUrlImage && other.dataUrl == dataUrl;

  @override
  int get hashCode => dataUrl.hashCode;
}

/// Identifies a [DataUrlImage] in the image cache without holding its text.
@immutable
class DataUrlImageKey {
  factory DataUrlImageKey(String value) {
    final id = BinaryRef.idOf(value);
    return id == null ? DataUrlImageKey._inline(value) : DataUrlImageKey._blob(id);
  }

  DataUrlImageKey._inline(String dataUrl)
    : _blobId = null,
      _length = dataUrl.length,
      _hash = dataUrl.hashCode,
      _tail = dataUrl.substring(math.max(0, dataUrl.length - 32));

  const DataUrlImageKey._blob(this._blobId) : _length = 0, _hash = 0, _tail = '';

  final String? _blobId;
  final int _length;
  final int _hash;
  final String _tail;

  @override
  bool operator ==(Object other) =>
      other is DataUrlImageKey &&
      other._blobId == _blobId &&
      other._length == _length &&
      other._hash == _hash &&
      other._tail == _tail;

  @override
  int get hashCode => _blobId?.hashCode ?? Object.hash(_length, _hash);
}

class NotePhotoImage extends StatelessWidget {
  const NotePhotoImage(this.photo, {super.key});

  final String photo;

  @override
  Widget build(BuildContext context) {
    const fallback = Center(child: Icon(CupertinoIcons.photo));
    return LayoutBuilder(
      builder: (context, constraints) {
        final ratio = MediaQuery.devicePixelRatioOf(context);
        final source = DataUrlImage(photo, binaries: AppScope.binariesOf(context));
        return ReloadableImage.wrap(
          Image(
            image: ResizeImage(
              source,
              width: (constraints.maxWidth * ratio).ceil().clamp(1, 1600),
              height: (constraints.maxHeight * ratio).ceil().clamp(1, 1600),
              policy: ResizeImagePolicy.fit,
            ),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback,
          ),
          source,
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
