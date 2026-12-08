import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/app_passcode.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  test('each passcode gets a fresh salt and a verifiable hash', () async {
    const pin = '012345';
    final first = await AppPasscode.hash(pin);
    final second = await AppPasscode.hash(pin);
    expect(first.split(':')[1], isNot(second.split(':')[1]));
    expect(first, startsWith('v1:'));
    expect(AppPasscode.needsRehash(first), isFalse);
    expect(await AppPasscode.verify(pin, first), isTrue);
    expect(await AppPasscode.verify('123450', first), isFalse);
    const legacy = 'v1:AAECAwQFBgcICQoLDA0ODw==:UTlLVv5gSoMgRDHVh6jC2Zxc1zX/hZV7edf76/tYV0M=';
    expect(await AppPasscode.verify(pin, legacy), isTrue);
    const android = 'v2:AAECAwQFBgcICQoLDA0ODw==:CCVxayjBvoconKyQtmDquQB5cSTZMlmQeMm9BqUIBXQ=';
    expect(await AppPasscode.verify(pin, android), isTrue);
    expect(AppPasscode.needsRehash(android), isTrue);
    expect(await AppPasscode.verify(pin, 'v1:broken:record'), isFalse);
    expect(await AppPasscode.verify(pin, 'v2:x:y'), isFalse);
    expect(() => AppPasscode.hash('123'), throwsArgumentError);
  });

  test('existing device locks and stale passcode writes keep their meaning', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('passcode');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    final original = await store.appLockCredential();
    expect(original.enabled, isFalse);
    await store.setAppLock(true);
    expect((await store.appLockCredential()).stored, true);
    expect(await store.replaceAppLock(original, AppLockCredential.off), isFalse);
    expect((await store.startupPreferences(readAppLock: true)).appLock, isTrue);
    expect(await store.watchAppLock().first, isTrue);
  });
}
