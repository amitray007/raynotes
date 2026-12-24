import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/storage_health.dart';
import 'package:raynotes/l10n/delegates.dart';
import 'package:raynotes/ui/storage_notices.dart';

void main() {
  testWidgets('a damaged file and each run of failed writes show one notice', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: localizationsDelegates,
        home: const SizedBox(),
      ),
    );
    final health = StorageHealth()..damaged = true;
    var seen = 0;
    health.markSeen = () async => seen++;
    StorageNotices(health, () => navigator.currentState);
    Future<void> expectNotice(String title) async {
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
    }

    await tester.pumpAndSettle();
    expect(seen, 0);
    await expectNotice('Some Notes May Be Missing');
    expect(seen, 1);
    for (var run = 0; run < 2; run++) {
      health.writesFailing.value = true;
      await expectNotice('Couldn’t save note');
      health.writesFailing.value = false;
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t save note'), findsNothing);
    }
  });
}
