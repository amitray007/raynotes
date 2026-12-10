import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

Stream<({bool camera, bool microphone})> watchWebCapture() => const Stream.empty();

Future<XFile?> captureWebPhoto(BuildContext context, {required bool scan}) =>
    throw UnsupportedError('Web only');

Future<XFile?> captureWebAudio(Future<bool> Function() confirm, int maxBytes) =>
    throw UnsupportedError('Web only');
