import 'package:flutter/widgets.dart';

import 'note_editor_screen.dart';

void prefetchEditor({required bool whenIdle}) {}

Widget buildNoteEditor(String noteId, {required bool isNew, Future<void> Function()? create}) =>
    NoteEditorScreen(noteId: noteId, isNew: isNew, created: create?.call());
