import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import 'editor_commands.dart';

/// Leading margin of every top-level block. Headings draw their collapse
/// chevron in it, as Notes does.
const blockGutter = 20.0;

/// Shares fold state across mounted blocks. Text edits cannot change it.
class CollapsibleBlocks {
  CollapsibleBlocks(this.editor) {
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
  late final StreamSubscription<EditorTransactionValue> _transactions;

  bool hides(Node node) => _hidden.value.contains(node);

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
    _hidden.dispose();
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
    final collapsed = node.type == HeadingBlockKeys.type && node.attributes[collapsedKey] == true;
    final body = Stack(
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: blockGutter),
          child: node.type == HeadingBlockKeys.type
              ? _HeadingSpace(blocks: blocks, node: node, child: widget.child)
              : widget.child,
        ),
        if (collapsed)
          PositionedDirectional(
            top: 0,
            bottom: 0,
            start: 0,
            width: blockGutter,
            child: _Chevron(
              collapsed: collapsed,
              onTap: () => toggleCollapsed(blocks.editor, node),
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
            alignment: AlignmentDirectional.topStart,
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

/// Space above a heading that comes straight after text. Notes separates them
/// with a blank line; without one the heading would sit closer to the text
/// above than to its own.
const headingGap = 12.0;

class _HeadingSpace extends StatelessWidget {
  const _HeadingSpace({required this.blocks, required this.node, required this.child});

  final CollapsibleBlocks blocks;
  final Node node;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final previous = node.previous;
    if (previous == null || previous.type == HeadingBlockKeys.type) return child;
    return ListenableBuilder(
      listenable: Listenable.merge([previous, blocks._hidden]),
      child: child,
      builder: (_, child) {
        final afterText = previous.delta?.isNotEmpty == true && !blocks.hides(previous);
        return Padding(
          padding: EdgeInsets.only(top: afterText ? headingGap : 0),
          child: child,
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
      label: collapsed ? context.l10n.expandSection : context.l10n.collapseSection,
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
