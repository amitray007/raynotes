import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:image_picker/image_picker.dart';

import '../note_actions.dart';
import '../widgets/dialogs.dart';
import 'editor_commands.dart';

/// Photos are stored inside the note, so they sync with it. The picker scales
/// them down first to keep notes small.
const _maxSide = 1600.0;
const _quality = 80;
const _maxBytes = 1500 * 1024;

/// Where a photo can come from; the web has no camera.
final photoSources = [
  if (!kIsWeb) const MenuAction(ImageSource.camera, 'Take Photo', icon: CupertinoIcons.camera),
  const MenuAction(ImageSource.gallery, 'Choose Photo', icon: CupertinoIcons.photo),
];

/// Picks a photo from [source], then runs [placeCaret] and inserts it below the
/// current line. The caret moves only once a photo was actually chosen.
Future<void> attachPhoto(
  BuildContext context,
  EditorState editor,
  ImageSource source,
  VoidCallback placeCaret,
) async {
  final XFile? file;
  try {
    file = await ImagePicker().pickImage(
      source: source,
      maxWidth: _maxSide,
      maxHeight: _maxSide,
      imageQuality: _quality,
    );
  } catch (_) {
    if (context.mounted) showToast(context, 'Couldn’t open photos');
    return;
  }
  if (file == null) return;
  final bytes = await file.readAsBytes();
  if (bytes.length > _maxBytes) {
    if (context.mounted) showToast(context, 'That photo is too large');
    return;
  }
  placeCaret();
  await insertImage(editor, base64Encode(bytes));
}
