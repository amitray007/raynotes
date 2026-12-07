import 'package:flutter/cupertino.dart';

import '../../data/models.dart';
import '../../theme/tokens.dart';

/// Note Options: Read Only and the text size of one note. [onChanged] runs
/// at each change, so the note behind the sheet updates as it is set.
Future<void> showNoteOptions(
  BuildContext context, {
  required Note note,
  required void Function({bool? readOnly, NoteTextSize? textSize}) onChanged,
}) => showCupertinoModalPopup<void>(
  context: context,
  builder: (context) => _NoteOptionsSheet(note: note, onChanged: onChanged),
);

class _NoteOptionsSheet extends StatefulWidget {
  const _NoteOptionsSheet({required this.note, required this.onChanged});

  final Note note;
  final void Function({bool? readOnly, NoteTextSize? textSize}) onChanged;

  @override
  State<_NoteOptionsSheet> createState() => _NoteOptionsSheetState();
}

class _NoteOptionsSheetState extends State<_NoteOptionsSheet> {
  late bool _readOnly = widget.note.readOnly;
  late NoteTextSize _size = widget.note.textSize;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final label = NotesText.body.copyWith(color: colors.label);
    return Container(
      decoration: BoxDecoration(
        color: colors.groupedBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
        NotesMetrics.gutter,
        16,
        NotesMetrics.gutter,
        MediaQuery.of(context).padding.bottom + 20,
      ),
      child: DefaultTextStyle(
        style: label,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Note Options',
                    style: NotesText.headline.copyWith(color: colors.label),
                  ),
                ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('Done', style: label.copyWith(color: colors.accent)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _Card(
              colors: colors,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Read Only'),
                        Text(
                          'Turn on to stop editing this note.',
                          style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
                        ),
                      ],
                    ),
                  ),
                  CupertinoSwitch(
                    value: _readOnly,
                    activeTrackColor: colors.accent,
                    onChanged: (value) {
                      setState(() => _readOnly = value);
                      widget.onChanged(readOnly: value);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _Card(
              colors: colors,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Text Size'),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<NoteTextSize>(
                      groupValue: _size,
                      children: {
                        for (final size in NoteTextSize.values)
                          size: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              size.label,
                              style: NotesText.subheadline.copyWith(color: colors.label),
                            ),
                          ),
                      },
                      onValueChanged: (size) {
                        if (size == null) return;
                        setState(() => _size = size);
                        widget.onChanged(textSize: size);
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Applies to this note only.',
                    style: NotesText.footnote.copyWith(color: colors.secondaryLabel),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.colors, required this.child});

  final NotesColors colors;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: colors.cell, borderRadius: BorderRadius.circular(18)),
    child: child,
  );
}
