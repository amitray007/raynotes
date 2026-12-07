import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/main.dart' show afterFirstFrame;

void main() {
  testWidgets('startup runs after the first frame without input or another frame', (tester) async {
    final events = <String>[];
    final startup = afterFirstFrame(() async => events.add('startup'));

    expect(events, isEmpty);
    await tester.pumpWidget(
      Builder(
        builder: (_) {
          events.add('build');
          return const SizedBox();
        },
      ),
    );

    expect(events, ['build']);
    await tester.idle();
    await startup;
    expect(events, ['build', 'startup']);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
