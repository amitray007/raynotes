import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/strings.dart';
import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../theme/tokens.dart';
import 'attachments.dart';

class AttachmentBlockBuilder extends BlockComponentBuilder {
  AttachmentBlockBuilder(this.editor);

  final EditorState editor;

  @override
  BlockComponentWidget build(BlockComponentContext context) =>
      _AttachmentBlock(key: context.node.key, node: context.node, editor: editor);
}

class _AttachmentBlock extends BlockComponentStatefulWidget {
  const _AttachmentBlock({super.key, required super.node, required this.editor})
    : super(configuration: const BlockComponentConfiguration());

  final EditorState editor;

  @override
  State<_AttachmentBlock> createState() => _AttachmentBlockState();
}

class _AttachmentBlockState extends State<_AttachmentBlock> with SelectableMixin {
  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    final attachment = NoteAttachment.fromAttributes(widget.node.attributes);
    final child = attachment == null
        ? Padding(padding: EdgeInsets.all(10), child: Text(context.l10n.attachmentUnavailable))
        : AttachmentTile(
            attachment: attachment,
            onRemove: !editor.editable
                ? null
                : () {
                    final transaction = editor.transaction..deleteNode(widget.node);
                    if (editor.document.root.children.length == 1) {
                      transaction.insertNode(widget.node.path, paragraphNode());
                    }
                    transaction.afterSelection = null;
                    editor.apply(transaction);
                  },
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: BlockSelectionContainer(
        node: widget.node,
        delegate: this,
        listenable: editor.selectionNotifier,
        remoteSelection: editor.remoteSelections,
        blockColor: NotesColors.of(context).selection,
        supportTypes: const [BlockSelectionType.block],
        child: child,
      ),
    );
  }

  @override
  Position start() => Position(path: widget.node.path);

  @override
  Position end() => Position(path: widget.node.path, offset: 1);

  @override
  Position getPositionInOffset(Offset start) => end();

  @override
  CursorStyle get cursorStyle => CursorStyle.cover;

  @override
  bool get shouldCursorBlink => false;

  @override
  Rect getBlockRect({bool shiftWithBaseOffset = false}) => Offset.zero & context.size!;

  @override
  Rect? getCursorRectInPosition(Position position, {bool shiftWithBaseOffset = false}) =>
      getBlockRect();

  @override
  List<Rect> getRectsInSelection(Selection selection, {bool shiftWithBaseOffset = false}) => [
    getBlockRect(),
  ];

  @override
  Selection getSelectionInRange(Offset start, Offset end) =>
      Selection(start: this.start(), end: this.end());

  @override
  Offset localToGlobal(Offset offset, {bool shiftWithBaseOffset = false}) =>
      (context.findRenderObject()! as RenderBox).localToGlobal(offset);
}

/// Mount visible photos after the editor's first layout. Keep AppFlowy's
/// normal image rendering, alignment and resize handles once mounted.
class NotePhoto extends StatefulWidget {
  const NotePhoto({super.key, required this.view, required this.node, required this.child});

  final ValueListenable<AttachmentView> view;
  final Node node;
  final Widget child;

  @override
  State<NotePhoto> createState() => _NotePhotoState();
}

class _NotePhotoState extends State<NotePhoto> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final align = switch (widget.node.attributes[ImageBlockKeys.align]) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };
    return Align(
      alignment: align,
      child: ValueListenableBuilder(
        valueListenable: widget.view,
        child: _ready ? widget.child : null,
        builder: (context, view, child) {
          final small = view == AttachmentView.small;
          return ConstrainedBox(
            constraints: BoxConstraints(maxWidth: small ? 144 : double.infinity),
            child: child ?? SizedBox(height: small ? 90 : 150),
          );
        },
      ),
    );
  }
}
