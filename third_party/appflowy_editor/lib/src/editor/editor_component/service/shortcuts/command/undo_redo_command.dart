import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';

/// Undo key event.
///
/// - support
///   - Android hardware keyboard
///   - desktop
///   - web
///
final CommandShortcutEvent undoCommand = CommandShortcutEvent(
  key: 'undo',
  getDescription: () => AppFlowyEditorL10n.current.cmdUndo,
  command: 'ctrl+z',
  macOSCommand: 'cmd+z,ctrl+z',
  handler: _undoCommandHandler,
);

CommandShortcutEventHandler _undoCommandHandler = (editorState) {
  editorState.undoManager.undo();

  return KeyEventResult.handled;
};

/// Redo key event.
///
/// - support
///   - Android hardware keyboard
///   - desktop
///   - web
///
final CommandShortcutEvent redoCommand = CommandShortcutEvent(
  key: 'redo',
  getDescription: () => AppFlowyEditorL10n.current.cmdRedo,
  command: 'ctrl+y,ctrl+shift+z',
  macOSCommand: 'cmd+shift+z,ctrl+y,ctrl+shift+z',
  handler: _redoCommandHandler,
);

CommandShortcutEventHandler _redoCommandHandler = (editorState) {
  editorState.undoManager.redo();

  return KeyEventResult.handled;
};
