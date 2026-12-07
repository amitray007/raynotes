import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../note_actions.dart';
import '../widgets/dialogs.dart';
import 'editor_commands.dart';

/// Photos are stored inside the note, so they sync with it. The picker scales
/// them down first to keep notes small.
const _maxSide = 1600.0;
const _quality = 80;
const _maxBytes = 1500 * 1024;

/// Asks where the photo comes from, then inserts it below the current line.
Future<void> attachPhoto(BuildContext context, EditorState editor) async {
  final caret = editor.selection;
  final source = await showActionMenu<ImageSource>(
    context,
    actions: [
      if (!kIsWeb) const MenuAction(ImageSource.camera, 'Take Photo'),
      const MenuAction(ImageSource.gallery, 'Choose Photo'),
    ],
  );
  if (source == null) return;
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
  editor.selection = caret;
  await insertImage(editor, base64Encode(bytes));
}
