import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/ui/app_lock.dart';
import 'package:raynotes/ui/storage_screen.dart';

void main() {
  test('App Lock asks again only after the chosen delay', () {
    expect(appLockExpired(AppLockDelay.immediately, Duration.zero), isTrue);
    expect(appLockExpired(AppLockDelay.oneMinute, const Duration(seconds: 59)), isFalse);
    expect(appLockExpired(AppLockDelay.oneMinute, const Duration(minutes: 1)), isTrue);
    expect(appLockExpired(AppLockDelay.fiveMinutes, const Duration(minutes: 4)), isFalse);
  });

  test('sizes read in B, KB and MB', () {
    expect(formatBytes(900), '900 B');
    expect(formatBytes(2048), '2.0 KB');
    expect(formatBytes(3 * 1024 * 1024), '3.0 MB');
  });
}
