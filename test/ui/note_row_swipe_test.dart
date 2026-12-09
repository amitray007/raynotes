import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/theme/tokens.dart';
import 'package:raynotes/ui/widgets/note_row.dart';

const _note = Note(
  id: 'swipe',
  folderId: 'notes',
  document: {},
  title: 'Swipe this note',
  preview: 'Body',
  plainText: 'Body',
  tags: [],
  createdAt: 0,
  updatedAt: 0,
  editedAt: 0,
);

void main() {
  for (final width in [224.0, 320.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('swipe captions fit at ${width}dp and ${scale}x text', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 600);
        addTearDown(tester.view.reset);
        var moved = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: notesTheme(Brightness.light),
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: CustomScrollView(
                  slivers: [
                    NoteSliver(
                      notes: const [_note],
                      rowBuilder: (note) => NoteRow(
                        note: note,
                        onTap: () {},
                        trailingActions: [
                          SwipeAction(
                            label: 'More',
                            icon: CupertinoIcons.ellipsis,
                            color: Colors.grey,
                            onPressed: () {},
                          ),
                          SwipeAction(
                            label: 'Move',
                            icon: CupertinoIcons.folder,
                            color: Colors.blue,
                            onPressed: () => moved = true,
                          ),
                          SwipeAction(
                            label: 'Delete permanently',
                            icon: CupertinoIcons.trash,
                            color: Colors.red,
                            onPressed: () {},
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.drag(find.byType(NoteRow), Offset(-width, 0));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final caption = find.text('Move').hitTestable();
        expect(caption, findsOneWidget);
        expect(tester.getSize(caption).height, closeTo(16 * scale, 1));
        await tester.tap(caption);
        await tester.pumpAndSettle();
        expect(moved, isTrue);
      });
    }
  }
}
