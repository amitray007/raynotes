import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

import '../data/blobs/blob_store.dart';
import '../l10n/strings.dart';
import '../theme/tokens.dart';
import '../ui/editor/scan_pdf.dart' deferred as pdf;

web.MediaDevices? get _mediaDevices {
  final navigator = web.window.navigator;
  if (!web.window.isSecureContext || !navigator.has('mediaDevices')) return null;
  final devices = navigator.mediaDevices;
  return devices.has('getUserMedia') ? devices : null;
}

({String mime, String extension})? get _audioFormat {
  if (!web.window.getProperty<JSAny?>('MediaRecorder'.toJS).isA<JSFunction>()) return null;

  // Android decodes Opus in WebM or Ogg, and AAC in MP4. The file name must match the container.
  const formats = [
    (mime: 'audio/webm;codecs=opus', extension: 'webm'),
    (mime: 'audio/ogg;codecs=opus', extension: 'ogg'),
    (mime: 'audio/mp4;codecs=mp4a.40.2', extension: 'm4a'),
    (mime: 'audio/mp4', extension: 'm4a'),
  ];
  for (final format in formats) {
    if (web.MediaRecorder.isTypeSupported(format.mime)) return format;
  }
  return null;
}

Stream<({bool camera, bool microphone})> watchWebCapture() {
  final devices = _mediaDevices;
  if (devices == null || !devices.has('enumerateDevices')) return const Stream.empty();
  return Stream.multi((controller) {
    var revision = 0;
    Future<void> refresh() async {
      final request = ++revision;
      var camera = false;
      var microphone = false;
      try {
        final available = (await devices.enumerateDevices().toDart).toDart;
        camera = available.any((device) => device.kind == 'videoinput');
        microphone = available.any((device) => device.kind == 'audioinput') && _audioFormat != null;
      } catch (_) {
        // Enumeration can fail in a background or restricted document.
      }
      if (request == revision && !controller.isClosed) {
        controller.add((camera: camera, microphone: microphone));
      }
    }

    final changed = ((web.Event _) => unawaited(refresh())).toJS;
    devices.addEventListener('devicechange', changed);
    web.document.addEventListener('visibilitychange', changed);
    controller.onCancel = () {
      revision++;
      devices.removeEventListener('devicechange', changed);
      web.document.removeEventListener('visibilitychange', changed);
    };
    unawaited(refresh());
  });
}

Future<XFile?> captureWebAudio(Future<bool> Function() confirm, int maxBytes) async {
  final devices = _mediaDevices;
  final format = _audioFormat;
  if (devices == null || format == null) return null;
  final web.MediaStream media;
  try {
    media = await devices.getUserMedia(web.MediaStreamConstraints(audio: true.toJS)).toDart;
  } catch (error) {
    if (error.isA<web.DOMException>()) {
      if ((error as web.DOMException).name == 'NotAllowedError') {
        throw PlatformException(code: 'MICROPHONE_PERMISSION');
      }
    }
    rethrow;
  }

  try {
    final recorder = web.MediaRecorder(
      media,
      web.MediaRecorderOptions(mimeType: format.mime, audioBitsPerSecond: 48000),
    );
    final chunks = <web.Blob>[];
    final stopped = Completer<void>();
    var size = 0;
    var failed = false;
    recorder.ondataavailable = ((web.BlobEvent event) {
      size += event.data.size;
      if (size <= maxBytes && event.data.size > 0) chunks.add(event.data);
      if (size > maxBytes && recorder.state != 'inactive') recorder.stop();
    }).toJS;
    recorder.onerror = ((web.Event _) {
      failed = true;
    }).toJS;
    recorder.onstop = ((web.Event _) => stopped.complete()).toJS;
    recorder.start(1000);
    try {
      final save = await confirm();
      if (recorder.state != 'inactive') recorder.stop();
      if (!save) return null;
      await stopped.future;
      if (failed) throw StateError('Audio recording failed');
      if (size > maxBytes) throw const BlobTooLarge();
      if (size == 0) return null;
      final blob = web.Blob(chunks.toJS, web.BlobPropertyBag(type: recorder.mimeType));
      return XFile.fromData(
        await _readBlob(blob),
        name: 'Recording.${format.extension}',
        mimeType: recorder.mimeType.split(';').first,
      );
    } finally {
      recorder
        ..ondataavailable = null
        ..onerror = null
        ..onstop = null;
      if (recorder.state != 'inactive') recorder.stop();
    }
  } finally {
    _stopTracks(media);
  }
}

Future<XFile?> captureWebPhoto(BuildContext context, {required bool scan}) async {
  final devices = _mediaDevices;
  if (devices == null) return null;
  final media = await devices
      .getUserMedia(
        web.MediaStreamConstraints(
          video: web.MediaTrackConstraints(
            facingMode: web.ConstrainDOMStringParameters(ideal: 'environment'.toJS),
            width: web.ConstrainULongRange(ideal: 1600),
            height: web.ConstrainULongRange(ideal: 1600),
          ),
        ),
      )
      .toDart;
  final web.HTMLCanvasElement? frame;
  try {
    if (!context.mounted) return null;
    frame = await showCupertinoDialog<web.HTMLCanvasElement>(
      context: context,
      builder: (_) => _CameraDialog(media: media),
    );
  } finally {
    _stopTracks(media);
  }
  if (frame == null || !context.mounted) return null;
  final photo = await _jpeg(frame);
  if (!scan) return XFile.fromData(photo, name: 'Photo.jpg', mimeType: 'image/jpeg');
  if (!context.mounted) return null;
  final name = context.l10n.scannedDocument;
  final aspectRatio = frame.width / frame.height;
  final crop = await showCupertinoDialog<Rect>(
    context: context,
    builder: (_) => _CropDialog(photo: photo, aspectRatio: aspectRatio),
  );
  if (crop == null || !context.mounted) return null;
  final bytes = crop == _wholePhoto ? photo : await _jpeg(_cropFrame(frame, crop));
  await pdf.loadLibrary();
  return XFile.fromData(await pdf.scanPdf(bytes), name: '$name.pdf', mimeType: 'application/pdf');
}

void _stopTracks(web.MediaStream media) {
  for (final track in media.getTracks().toDart) {
    track.stop();
  }
}

Future<Uint8List> _readBlob(web.Blob blob) async =>
    (await blob.arrayBuffer().toDart).toDart.asUint8List();

Future<Uint8List> _jpeg(web.HTMLCanvasElement canvas) async {
  final encoded = Completer<web.Blob?>();
  canvas.toBlob(((web.Blob? blob) => encoded.complete(blob)).toJS, 'image/jpeg', 0.8.toJS);
  final blob = await encoded.future;
  if (blob == null) throw StateError('Camera frame is unavailable');
  return _readBlob(blob);
}

web.HTMLCanvasElement _snapshot(web.HTMLVideoElement video) {
  final scale = math.min(1, 1600 / math.max(video.videoWidth, video.videoHeight));
  final canvas = web.HTMLCanvasElement()
    ..width = math.max(1, (video.videoWidth * scale).round())
    ..height = math.max(1, (video.videoHeight * scale).round());
  canvas.context2D.drawImage(video, 0, 0, canvas.width, canvas.height);
  return canvas;
}

const _wholePhoto = Rect.fromLTWH(0, 0, 1, 1);

web.HTMLCanvasElement _cropFrame(web.HTMLCanvasElement frame, Rect crop) {
  final width = math.max(1, (crop.width * frame.width).round());
  final height = math.max(1, (crop.height * frame.height).round());
  final canvas = web.HTMLCanvasElement()
    ..width = width
    ..height = height;
  canvas.context2D.drawImage(
    frame,
    crop.left * frame.width,
    crop.top * frame.height,
    crop.width * frame.width,
    crop.height * frame.height,
    0,
    0,
    width,
    height,
  );
  return canvas;
}

class _CameraDialog extends StatefulWidget {
  const _CameraDialog({required this.media});
  final web.MediaStream media;

  @override
  State<_CameraDialog> createState() => _CameraDialogState();
}

class _CameraDialogState extends State<_CameraDialog> with WidgetsBindingObserver {
  web.HTMLVideoElement? _video;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _video
      ?..srcObject = null
      ..onloadeddata = null
      ..onerror = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  void _connect(Object element) {
    final video = _video = element as web.HTMLVideoElement;
    video
      ..autoplay = true
      ..muted = true
      ..playsInline = true
      ..onloadeddata = ((web.Event _) {
        if (mounted) setState(() => _ready = true);
      }).toJS
      ..onerror = ((web.Event _) {
        if (mounted) setState(() => _failed = true);
      }).toJS
      ..srcObject = widget.media;
    video.style
      ..objectFit = 'contain'
      ..pointerEvents = 'none';
  }

  @override
  Widget build(BuildContext context) => CupertinoAlertDialog(
    title: Text(context.l10n.takePhoto),
    content: _failed
        ? Text(context.l10n.couldntAddAttachment)
        : SizedBox(
            height: 168,
            width: 224,
            child: HtmlElementView.fromTagName(tagName: 'video', onElementCreated: _connect),
          ),
    actions: [
      CupertinoDialogAction(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.cancel),
      ),
      CupertinoDialogAction(
        onPressed: _ready && !_failed ? () => Navigator.of(context).pop(_snapshot(_video!)) : null,
        isDefaultAction: true,
        child: Text(context.l10n.takePhoto),
      ),
    ],
  );
}

class _CropDialog extends StatefulWidget {
  const _CropDialog({required this.photo, required this.aspectRatio});

  final Uint8List photo;
  final double aspectRatio;

  @override
  State<_CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<_CropDialog> {
  Rect _crop = _wholePhoto;
  Offset _start = Offset.zero;

  Offset _fraction(Offset point, Size size) =>
      Offset((point.dx / size.width).clamp(0, 1), (point.dy / size.height).clamp(0, 1));

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final colors = NotesColors.of(context);
    return CupertinoAlertDialog(
      title: Text(strings.cropScan),
      content: Column(
        children: [
          const SizedBox(height: 8),
          Text(strings.dragToCropScan),
          const SizedBox(height: 8),
          SizedBox(
            width: math.min(224, 200 * widget.aspectRatio),
            height: math.min(200, 224 / widget.aspectRatio),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = constraints.biggest;
                return GestureDetector(
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (event) => _start = _fraction(event.localPosition, size),
                  onPanUpdate: (event) {
                    final crop = Rect.fromPoints(_start, _fraction(event.localPosition, size));
                    if (crop.width >= 0.05 && crop.height >= 0.05) setState(() => _crop = crop);
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(widget.photo, fit: BoxFit.fill),
                      CustomPaint(painter: _CropOutline(_crop, colors.accent)),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(_crop),
          isDefaultAction: true,
          child: Text(strings.done),
        ),
      ],
    );
  }
}

class _CropOutline extends CustomPainter {
  const _CropOutline(this.crop, this.color);
  final Rect crop;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final selection = Rect.fromLTRB(
      crop.left * size.width,
      crop.top * size.height,
      crop.right * size.width,
      crop.bottom * size.height,
    );
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(selection);
    canvas.drawPath(outside, Paint()..color = const Color(0x88000000));
    canvas.drawRect(
      selection,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CropOutline oldDelegate) =>
      crop != oldDelegate.crop || color != oldDelegate.color;
}
