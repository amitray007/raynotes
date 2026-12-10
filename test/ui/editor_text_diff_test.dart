// ignore: implementation_imports
import 'package:appflowy_editor/src/editor/editor_component/service/ime/text_diff.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('finds a one-character edit inside a long paragraph', () {
    final prefix = 'A' * 20000;
    final suffix = 'B' * 29999;
    final before = '${prefix}x$suffix';
    final after = '${prefix}y$suffix';

    final diff = getDiff(before, after, prefix.length + 1);

    expect((diff.start, diff.deleted, diff.inserted), (20000, 'x', 'y'));
  });

  test('preserves the diff for ambiguous edits in repeated text', () {
    final insert = getDiff('AAAA', 'AAAAA', 3);
    expect((insert.start, insert.deleted, insert.inserted), (4, '', 'A'));

    final delete = getDiff('AAAAA', 'AAAA', 2);
    expect((delete.start, delete.deleted, delete.inserted), (2, 'A', ''));
  });
}
