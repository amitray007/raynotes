import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../theme/tokens.dart';
import 'editor_commands.dart';

/// Left margin of every top-level block. Headings draw their collapse
/// chevron in it, as Notes does.
const blockGutter = 20.0;

/// Shares fold state across mounted blocks. Text edits cannot change it.
class CollapsibleBlocks {
  CollapsibleBlocks(this.editor) {
    editor.selectionNotifier.addListener(_onSelection);
    _transactions = editor.transactionStream.listen((event) {
      final (time, transaction, _) = event;
      if (time == TransactionTime.after &&
          transaction.operations.any((op) => op.path.length == 1 && op is! UpdateTextOperation)) {
        _updateFolds();
      }
    });
    _updateFolds();
  }

  final EditorState editor;
  final _hidden = ValueNotifier<Set<Node>>({});
  final _editing = ValueNotifier(false);
  late final StreamSubscription<EditorTransactionValue> _transactions;

  bool hides(Node node) => _hidden.value.contains(node);

  void _onSelection() => _editing.value = editor.selection != null;

  void _updateFolds() {
    final hidden = Set<Node>.identity();
    int? foldedLevel;
    for (final node in editor.document.root.children) {
      if (node.type == HeadingBlockKeys.type) {
        final level = node.attributes[HeadingBlockKeys.level] as int? ?? 1;
        if (foldedLevel != null && level <= foldedLevel) foldedLevel = null;
        if (foldedLevel != null) {
          hidden.add(node);
        } else if (node.attributes[collapsedKey] == true) {
          foldedLevel = level;
        }
      } else if (foldedLevel != null) {
        hidden.add(node);
      }
    }
    if (!setEquals(hidden, _hidden.value)) _hidden.value = hidden;
  }

  Widget wrap(BuildContext context, {required Node node, required Widget child}) =>
      node.parent?.type == PageBlockKeys.type
      ? _FoldableBlock(blocks: this, node: node, child: child)
      : child;

  void dispose() {
    _transactions.cancel();
    editor.selectionNotifier.removeListener(_onSelection);
    _hidden.dispose();
    _editing.dispose();
  }
}

class _FoldableBlock extends StatefulWidget {
  const _FoldableBlock({required this.blocks, required this.node, required this.child});

  final CollapsibleBlocks blocks;
  final Node node;
  final Widget child;

  @override
  State<_FoldableBlock> createState() => _FoldableBlockState();
}

class _FoldableBlockState extends State<_FoldableBlock> {
  @override
  Widget build(BuildContext context) {
    final blocks = widget.blocks;
    final node = widget.node;
    final isHeading = node.type == HeadingBlockKeys.type;
    final collapsed = isHeading && node.attributes[collapsedKey] == true;
    final body = Stack(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: blockGutter),
          child: widget.child,
        ),
        if (isHeading)
          Positioned(
            top: 0,
            bottom: 0,
            left: 0,
            width: blockGutter,
            child: ValueListenableBuilder(
              valueListenable: blocks._editing,
              builder: (context, editing, child) =>
                  collapsed || editing ? child! : const SizedBox.shrink(),
              child: _Chevron(
                collapsed: collapsed,
                onTap: () => toggleCollapsed(blocks.editor, node),
              ),
            ),
          ),
      ],
    );
    return ValueListenableBuilder(
      valueListenable: blocks._hidden,
      child: body,
      builder: (context, hidden, child) {
        final hide = hidden.contains(node);
        return ClipRect(
          child: AnimatedAlign(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topLeft,
            heightFactor: hide ? 0 : 1,
            child: IgnorePointer(
              ignoring: hide,
              child: ExcludeSemantics(excluding: hide, child: child),
            ),
          ),
        );
      },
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
