import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/widgets.dart';

import 'editor_commands.dart';

/// Editor keys from Notes on a Mac. Each uses Command on Apple platforms and
/// Control elsewhere. [onLink] opens the link sheet for Command-K.
List<CommandShortcutEvent> notesCommandShortcuts({required VoidCallback onLink}) => [
  _key('Title', 'shift+t', (s) => applyBlockStyle(s, BlockStyle.title)),
  _key('Heading', 'shift+h', (s) => applyBlockStyle(s, BlockStyle.heading)),
  _key('Subheading', 'shift+j', (s) => applyBlockStyle(s, BlockStyle.subheading)),
  _key('Body', 'shift+b', (s) => applyBlockStyle(s, BlockStyle.body)),
  _key('Monostyled', 'shift+m', (s) => applyBlockStyle(s, BlockStyle.monostyled)),
  _key('Checklist', 'shift+l', toggleChecklist),
  _key('Mark as Checked', 'shift+u', toggleChecked),
  _key('Bulleted List', 'shift+digit 7,shift+ampersand', toggleBulletedList),
  _key('Numbered List', 'shift+digit 9,shift+parenthesis left', toggleNumberedList),
  _key('Block Quote', 'quote single', toggleQuote),
  _key('Add Link', 'k', (_) async => onLink()),
  // The editor's own link menu is replaced by the Notes link sheet above.
  ...standardCommandShortcutEvents.where((e) => e != showLinkMenuCommand),
];

/// [keys] uses the editor's key names (see appflowy's key_mapping.dart), comma
/// separated when a shifted key can arrive as either the digit or its symbol.
CommandShortcutEvent _key(String name, String keys, Future<void> Function(EditorState) run) {
  final each = keys.split(',');
  return CommandShortcutEvent(
    key: 'notes: $name',
    getDescription: () => name,
    command: each.map((k) => 'ctrl+$k').join(','),
    macOSCommand: each.map((k) => 'cmd+$k').join(','),
    handler: (state) {
      if (state.selection == null) return KeyEventResult.ignored;
      run(state);
      return KeyEventResult.handled;
    },
  );
}
