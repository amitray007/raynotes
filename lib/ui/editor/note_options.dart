import 'package:flutter/cupertino.dart';

import '../../data/models.dart';
import '../../data/note_content.dart';
import '../../theme/tokens.dart';
import '../widgets/dialogs.dart';
import '../widgets/glass.dart';
import 'editor_surface.dart';

List<MenuAction<String>> noteOptions(Note note) => [
  MenuAction(
    'fontAndSize',
    'Font & Size',
    icon: CupertinoIcons.textformat,
    submenu: [
      for (final font in NoteFont.values)
        MenuAction('font:${font.name}', font.label, checked: note.font == font),
      for (final size in NoteTextSize.values)
        MenuAction(
          'size:${size.name}',
          size.label,
          checked: note.textSize == size,
          dividerBefore: size == NoteTextSize.values.first,
        ),
    ],
  ),
  MenuAction('readOnly', 'Read Only', icon: CupertinoIcons.pencil_slash, checked: note.readOnly),
];

Future<void> showNoteOverview(BuildContext context, Note note) async {
  final overview = readNoteOverview(note.document);
  final title = readNoteText(note.document).title;
  await showCupertinoModalPopup<void>(
    context: context,
    builder: (context) {
      final colors = NotesColors.of(context);
      return SafeArea(
        minimum: const EdgeInsets.all(12),
        child: EditorSurface(
          radius: 24,
          padding: const EdgeInsets.fromLTRB(20, 10, 16, 20),
          child: DefaultTextStyle(
            style: NotesText.body.copyWith(color: colors.label),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Note Overview', style: NotesText.headline)),
                    GlassTextButton(label: 'Done', onPressed: () => Navigator.of(context).pop()),
                  ],
                ),
                if (title.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                _OverviewStat('Words', overview.words),
                _OverviewStat('Characters', overview.characters),
                _OverviewStat('Reading time (min)', overview.readingMinutes),
                _OverviewStat('Open tasks', overview.openTasks),
                _OverviewStat('Completed tasks', overview.completedTasks),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _OverviewStat extends StatelessWidget {
  const _OverviewStat(this.label, this.value);

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(
          '$value',
          style: NotesText.body.copyWith(color: NotesColors.of(context).secondaryLabel),
        ),
      ],
    ),
  );
}
