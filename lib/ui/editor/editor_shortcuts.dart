import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/strings.dart';
import 'editor_commands.dart';

/// Editor keys from Notes on a Mac. Each uses Command on Apple platforms and
/// Control elsewhere. [onLink] opens the link sheet for Command-K.
List<CommandShortcutEvent> notesCommandShortcuts({
  required VoidCallback onLink,
  AppLocalizations? strings,
}) {
  final l10n = strings ?? englishStrings;
  return [
    _key('title', l10n.title, 'shift+t', (s) => applyBlockStyle(s, BlockStyle.title)),
    _key('heading', l10n.heading, 'shift+h', (s) => applyBlockStyle(s, BlockStyle.heading)),
    _key(
      'subheading',
      l10n.subheading,
      'shift+j',
      (s) => applyBlockStyle(s, BlockStyle.subheading),
    ),
    _key('body', l10n.body, 'shift+b', (s) => applyBlockStyle(s, BlockStyle.body)),
    _key(
      'monostyled',
      l10n.monostyled,
      'shift+m',
      (s) => applyBlockStyle(s, BlockStyle.monostyled),
    ),
    _key('checklist', l10n.checklist, 'shift+l', toggleChecklist),
    _key('markAsChecked', l10n.markAsChecked, 'shift+u', toggleChecked),
    _key('bulletedList', l10n.bulletedList, 'shift+digit 7,shift+ampersand', toggleBulletedList),
    _key(
      'numberedList',
      l10n.numberedList,
      'shift+digit 9,shift+parenthesis left',
      toggleNumberedList,
    ),
    _key('blockQuote', l10n.blockQuote, 'quote single', toggleQuote),
    _key('addLink', l10n.addLink, 'k', (_) async => onLink()),
    // The editor's own link menu is replaced by the Notes link sheet above.
    ...standardCommandShortcutEvents.where((e) => e != showLinkMenuCommand),
  ];
}

/// [keys] uses the editor's key names (see appflowy's key_mapping.dart), comma
/// separated when a shifted key can arrive as either the digit or its symbol.
CommandShortcutEvent _key(
  String id,
  String name,
  String keys,
  Future<void> Function(EditorState) run,
) {
  final each = keys.split(',');
  return CommandShortcutEvent(
    key: 'notes: $id',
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
