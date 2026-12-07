import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';

import '../../theme/tokens.dart';
import 'editor_commands.dart';

/// Left margin of every top-level block. Headings draw their collapse
/// chevron in it, as Notes does.
const blockGutter = 20.0;

/// Wraps each top-level block: it adds the left margin, draws the chevron
/// beside headings, and folds away lines under a collapsed heading.
BlockComponentWrapper collapsibleBlockWrapper(EditorState editor) {
  return (context, {required node, required child}) => node.parent?.type == PageBlockKeys.type
      ? _CollapsibleBlock(editor: editor, node: node, child: child)
      : child;
}

class _CollapsibleBlock extends StatefulWidget {
  const _CollapsibleBlock({required this.editor, required this.node, required this.child});

  final EditorState editor;
  final Node node;
  final Widget child;

  @override
  State<_CollapsibleBlock> createState() => _CollapsibleBlockState();
}

class _CollapsibleBlockState extends State<_CollapsibleBlock> {
  StreamSubscription<Object?>? _changes;
  late bool _hidden = isHiddenByCollapse(widget.node);
  late bool _editing = widget.editor.selection != null;

  @override
  void initState() {
    super.initState();
    // Collapsing one heading changes which other blocks show, so every block
    // checks again after each edit.
    _changes = widget.editor.transactionStream.listen((_) => _refresh());
    widget.editor.selectionNotifier.addListener(_refresh);
  }

  @override
  void didUpdateWidget(_CollapsibleBlock old) {
    super.didUpdateWidget(old);
    _hidden = isHiddenByCollapse(widget.node);
  }

  void _refresh() {
    if (!mounted) return;
    final hidden = isHiddenByCollapse(widget.node);
    final editing = widget.editor.selection != null;
    if (hidden != _hidden || editing != _editing) {
      setState(() {
        _hidden = hidden;
        _editing = editing;
      });
    }
  }

  @override
  void dispose() {
    _changes?.cancel();
    widget.editor.selectionNotifier.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final isHeading = node.type == HeadingBlockKeys.type;
    final collapsed = isHeading && node.attributes[collapsedKey] == true;
    final body = Row(
      // A heading is one line, so its chevron centres on it.
      crossAxisAlignment: isHeading ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: blockGutter,
          child: isHeading && (collapsed || _editing)
              ? _Chevron(collapsed: collapsed, onTap: () => toggleCollapsed(widget.editor, node))
              : null,
        ),
        Expanded(child: widget.child),
      ],
    );
    // A folded block stays laid out at zero height, so the editor can still
    // measure it while it is out of sight.
    return ClipRect(
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        alignment: Alignment.topLeft,
        heightFactor: _hidden ? 0 : 1,
        child: IgnorePointer(ignoring: _hidden, child: body),
      ),
    );
  }
}

class _Chevron extends StatelessWidget {
  const _Chevron({required this.collapsed, required this.onTap});

  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Semantics(
      button: true,
      label: collapsed ? 'Expand Section' : 'Collapse Section',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Center(
            child: AnimatedRotation(
              turns: collapsed ? -0.25 : 0,
              duration: const Duration(milliseconds: 200),
              child: Icon(CupertinoIcons.chevron_down, size: 14, color: colors.accent),
            ),
          ),
        ),
      ),
    );
  }
}
