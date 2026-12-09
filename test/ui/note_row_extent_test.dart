import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/ui/widgets/note_row.dart';

void main() {
  testWidgets('note rows grow with the text size', (tester) async {
    final extents = <String, double>{};
    Future<void> measure(String name, double scale, {required bool folderLine}) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Builder(
            builder: (context) {
              extents[name] = noteRowExtent(context, folderLine: folderLine);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    }

    await measure('folder', 1, folderLine: false);
    await measure('mixed', 1, folderLine: true);
    await measure('large', 2, folderLine: true);
    // Two lines inside a folder, about the 60 pt of Notes; a third line
    // where the row names its folder.
    expect(extents['folder'], 62);
    expect(extents['mixed'], 84);
    // At 200% text every line doubles, so nothing clips.
    expect(extents['large'], 18 + 44 + 2 + 40 + 2 + 40);
  });
}
