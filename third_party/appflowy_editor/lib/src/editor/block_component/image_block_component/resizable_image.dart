import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:string_validator/string_validator.dart';

import 'base64_image.dart';

class ResizableImage extends StatefulWidget {
  const ResizableImage({
    super.key,
    required this.alignment,
    required this.editable,
    required this.onResize,
    required this.width,
    required this.src,
    this.height,
    this.imageProvider,
  });

  final String src;
  final ImageBlockProvider? imageProvider;
  final double width;
  final double? height;
  final Alignment alignment;
  final bool editable;

  final void Function(double width) onResize;

  @override
  State<ResizableImage> createState() => _ResizableImageState();
}

const _kImageBlockComponentMinWidth = 30.0;

class _ResizableImageState extends State<ResizableImage> {
  late double imageWidth;

  double initialOffset = 0;
  double moveDistance = 0;

  late ImageProvider _image;
  late bool _networkImage;

  @visibleForTesting
  bool onFocus = false;

  @override
  void initState() {
    super.initState();
    imageWidth = widget.width;
    _readSource();
  }

  @override
  void didUpdateWidget(covariant ResizableImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.src != widget.src ||
        oldWidget.imageProvider != widget.imageProvider) {
      _readSource();
    }
    if (oldWidget.width != widget.width) imageWidth = widget.width;
  }

  void _readSource() {
    final src = widget.src;
    _networkImage = false;
    final base64 = isBase64(src);
    final provided = widget.imageProvider?.call(src, base64);
    if (provided != null) {
      _image = provided;
    } else if (base64) {
      _image = MemoryImage(dataFromBase64String(src));
    } else if (isURL(src)) {
      _networkImage = true;
      _image = NetworkImage(src);
    } else {
      _image = FileImage(File(src));
    }
  }

  @override
  Widget build(BuildContext context) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Align(
      alignment: widget.alignment,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Keep the decode size stable while the resize handle is moving.
          final displayWidth = min(imageWidth, constraints.maxWidth);
          final decodeWidth = max(1, (displayWidth * pixelRatio).ceil());
          return SizedBox(
            width: max(_kImageBlockComponentMinWidth, imageWidth - moveDistance),
            height: widget.height,
            child: MouseRegion(
              onEnter: (event) => setState(() {
                onFocus = true;
              }),
              onExit: (event) => setState(() {
                onFocus = false;
              }),
              child: _buildResizableImage(context, decodeWidth),
            ),
          );
        },
      ),
    );
  }

  Widget _buildResizableImage(BuildContext context, int decodeWidth) {
    final child = Image(
      image: ResizeImage.resizeIfNeeded(decodeWidth, null, _image),
      gaplessPlayback: true,
      loadingBuilder: !_networkImage
          ? null
          : (context, child, loadingProgress) {
              if (loadingProgress == null ||
                  loadingProgress.cumulativeBytesLoaded == loadingProgress.expectedTotalBytes) {
                return child;
              }
              return _buildLoading(context);
            },
      errorBuilder: (context, error, stackTrace) => _buildError(context),
    );

    return Stack(
      children: [
        ReloadableImage.wrap(child, _image),
        if (widget.editable) ...[
          _buildEdgeGesture(
            context,
            top: 0,
            left: 5,
            bottom: 0,
            width: 5,
            onUpdate: (distance) {
              setState(() {
                moveDistance = distance;
              });
            },
          ),
          _buildEdgeGesture(
            context,
            top: 0,
            right: 5,
            bottom: 0,
            width: 5,
            onUpdate: (distance) {
              setState(() {
                moveDistance = -distance;
              });
            },
          ),
        ],
      ],
    );
  }

  Widget _buildLoading(BuildContext context) {
    return SizedBox(
      height: 150,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox.fromSize(
            size: const Size(18, 18),
            child: const CircularProgressIndicator(),
          ),
          SizedBox.fromSize(
            size: const Size(10, 10),
          ),
          Text(AppFlowyEditorL10n.current.loading),
        ],
      ),
    );
  }

  Widget _buildError(BuildContext context) {
    return Container(
      height: 100,
      width: imageWidth,
      alignment: Alignment.center,
      padding: const EdgeInsets.only(top: 8.0, bottom: 8.0),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(4.0)),
        border: Border.all(),
      ),
      child: Text(AppFlowyEditorL10n.current.imageLoadFailed),
    );
  }

  Widget _buildEdgeGesture(
    BuildContext context, {
    double? top,
    double? left,
    double? right,
    double? bottom,
    double? width,
    void Function(double distance)? onUpdate,
  }) {
    return Positioned(
      top: top,
      left: left,
      right: right,
      bottom: bottom,
      width: width,
      child: GestureDetector(
        onHorizontalDragStart: (details) {
          initialOffset = details.globalPosition.dx;
        },
        onHorizontalDragUpdate: (details) {
          if (onUpdate != null) {
            var offset = details.globalPosition.dx - initialOffset;
            if (widget.alignment == Alignment.center) {
              offset *= 2.0;
            }
            onUpdate(offset);
          }
        },
        onHorizontalDragEnd: (details) {
          imageWidth = max(_kImageBlockComponentMinWidth, imageWidth - moveDistance);
          initialOffset = 0;
          moveDistance = 0;

          widget.onResize(imageWidth);
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeLeftRight,
          child: onFocus
              ? Center(
                  child: Container(
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.5),
                      borderRadius: const BorderRadius.all(
                        Radius.circular(5.0),
                      ),
                      border: Border.all(color: Colors.white),
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}

typedef ImageReloads = ({Stream<String> events, String id});

/// Signals when image bytes for this source are ready to read again.
abstract interface class ImageAvailability {
  ImageReloads? get reloads;
}

class ReloadableImage extends StatefulWidget {
  const ReloadableImage._(this.image, this.reloads);

  static Widget wrap(Image image, ImageProvider source) => switch (source) {
        ImageAvailability(reloads: final reloads?) =>
          ReloadableImage._(image, reloads),
        _ => image,
      };

  final Image image;
  final ImageReloads reloads;

  @override
  State<ReloadableImage> createState() => _ReloadableImageState();
}

class _ReloadableImageState extends State<ReloadableImage> {
  StreamSubscription<String>? _subscription;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(ReloadableImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloads != widget.reloads) _listen();
  }

  void _listen() {
    unawaited(_subscription?.cancel());
    final reloads = widget.reloads;
    _subscription = reloads.events.where((id) => id == reloads.id).listen((_) async {
      await widget.image.image.evict();
      if (mounted && widget.reloads == reloads) setState(() => _revision++);
    });
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: ValueKey(_revision), child: widget.image);
}
