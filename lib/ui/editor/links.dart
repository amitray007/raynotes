import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';

import '../../theme/tokens.dart';
import '../widgets/glass.dart';
import 'editor_commands.dart';

/// Opens the Add Link sheet for the current selection and applies it.
Future<void> editLinkAtSelection(BuildContext context, EditorState editor) async {
  final selection = editor.selection;
  if (selection == null) return;
  final existing = linkAt(editor, selection);
  final result = await showLinkSheet(
    context,
    url: existing ?? '',
    name: selection.isSingle ? editor.getTextInSelection(selection).join() : '',
    editing: existing != null,
  );
  if (result == null) return;
  if (result.url.isEmpty) {
    await removeLink(editor, selection);
  } else {
    await setLink(editor, selection, name: result.name, url: result.url);
  }
}

/// The Notes "Add Link" sheet: an address and an optional name. An empty
/// address in the result means Remove Link.
Future<({String name, String url})?> showLinkSheet(
  BuildContext context, {
  String url = '',
  String name = '',
  bool editing = false,
}) {
  return showCupertinoModalPopup<({String name, String url})>(
    context: context,
    builder: (context) => _LinkSheet(url: url, name: name, editing: editing),
  );
}

/// Makes linked text open on tap. A long press selects it as usual, and the
/// link button in the format panel then edits or removes it.
TextSpanDecoratorForAttribute notesLinkDecorator() {
  return (context, node, index, text, before, after) {
    final href = text.attributes?[AppFlowyRichTextKeys.href] as String?;
    if (href == null) return before;
    // A long press is for selecting the text, so only a short tap opens it.
    var downAt = DateTime(0);
    final recognizer = TapGestureRecognizer()
      ..onTapDown = (_) {
        downAt = DateTime.now();
      }
      ..onTapUp = (_) {
        if (DateTime.now().difference(downAt) < kLongPressTimeout) safeLaunchUrl(href);
      };
    return TextSpan(style: before.style, text: text.text, recognizer: recognizer);
  };
}

class _LinkSheet extends StatefulWidget {
  const _LinkSheet({required this.url, required this.name, required this.editing});

  final String url;
  final String name;
  final bool editing;

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet> {
  late final _url = TextEditingController(text: widget.url);
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  void _done() {
    if (_url.text.trim().isEmpty) return;
    Navigator.of(context).pop((name: _name.text.trim(), url: _url.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final media = MediaQuery.of(context);
    // A popup has no Material ancestor, so text needs a default style here.
    return DefaultTextStyle(
      style: NotesText.body.copyWith(color: colors.label, decoration: TextDecoration.none),
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Container(
          decoration: BoxDecoration(
            color: colors.groupedBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + media.padding.bottom),
          child: SafeArea(
            top: false,
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    GlassIconButton(
                      icon: CupertinoIcons.xmark,
                      label: 'Cancel',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Text(
                        widget.editing ? 'Edit Link' : 'Add Link',
                        textAlign: TextAlign.center,
                        style: NotesText.headline.copyWith(color: colors.label),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: _url,
                      builder: (context, value, _) => GlassIconButton(
                        icon: CupertinoIcons.checkmark,
                        label: 'Done',
                        filled: true,
                        onPressed: value.text.trim().isEmpty ? null : _done,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Container(
                  decoration: BoxDecoration(
                    color: colors.cell,
                    borderRadius: BorderRadius.circular(NotesMetrics.groupRadius),
                  ),
                  child: Column(
                    children: [
                      _Field(
                        label: 'Link To',
                        controller: _url,
                        placeholder: 'URL',
                        autofocus: widget.url.isEmpty,
                        keyboardType: TextInputType.url,
                        onSubmitted: _done,
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: Container(height: 0.5, color: colors.separator),
                      ),
                      _Field(
                        label: 'Name',
                        controller: _name,
                        placeholder: 'Optional',
                        onSubmitted: _done,
                      ),
                    ],
                  ),
                ),
                if (widget.editing)
                  CupertinoButton(
                    onPressed: () => Navigator.of(context).pop((name: '', url: '')),
                    child: Text(
                      'Remove Link',
                      style: NotesText.body.copyWith(color: colors.destructive),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    required this.placeholder,
    required this.onSubmitted,
    this.autofocus = false,
    this.keyboardType,
  });

  final String label;
  final TextEditingController controller;
  final String placeholder;
  final VoidCallback onSubmitted;
  final bool autofocus;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return SizedBox(
      height: NotesMetrics.rowHeight,
      child: Row(
        children: [
          const SizedBox(width: 16),
          SizedBox(
            width: 76,
            child: Text(label, style: NotesText.body.copyWith(color: colors.label)),
          ),
          Expanded(
            child: CupertinoTextField.borderless(
              controller: controller,
              placeholder: placeholder,
              autofocus: autofocus,
              keyboardType: keyboardType,
              autocorrect: keyboardType != TextInputType.url,
              style: NotesText.body.copyWith(color: colors.label),
              placeholderStyle: NotesText.body.copyWith(color: colors.tertiaryLabel),
              onSubmitted: (_) => onSubmitted(),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}
