import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/app_passcode.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:webcrypto/webcrypto.dart' as native;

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

  test('native WebCrypto matches Android passcode records from WebCrypto 0.6.0', () async {
    const pin = '042817';
    const records = [
      ('v1:cm4tMC42LjAtZml4dHVyZQ==:K0WphcfjedOPYmbK0UO2gL3ICyDGefXxwmSwT7qFMGs=', 600000),
      ('v2:cm4tMC42LjAtZml4dHVyZQ==:RRT8FHF9O0CrnYzoZbngKr2dJuHpw8e1hON4RlXmKHI=', 100000),
    ];
    final key = await native.Pbkdf2SecretKey.importRawKey(utf8.encode(pin));
    for (final (record, iterations) in records) {
      final [_, salt, digest] = record.split(':');
      final bytes = await key.deriveBits(256, native.Hash.sha256, base64Decode(salt), iterations);
      expect(base64Encode(bytes), digest);
      expect(await AppPasscode.verify(pin, record), isTrue);
    }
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

  test('passkey changes retain the passcode and reject stale writes', () async {
    final db = await newDatabaseFactoryMemory().openDatabase('passkey');
    addTearDown(db.close);
    final store = await NotesStore.open(db);
    const hash = 'v1:AAECAwQFBgcICQoLDA0ODw==:UTlLVv5gSoMgRDHVh6jC2Zxc1zX/hZV7edf76/tYV0M=';
    const original = AppLockCredential(hash);
    const passkey = (credentialId: 'test-id', publicKey: 'test-public-key');
    expect(await store.replaceAppLock(await store.appLockCredential(), original), isTrue);
    expect(
      await store.replaceAppLock(original, AppLockCredential.withPasskey(hash, passkey)),
      isTrue,
    );
    expect(await store.replaceAppLock(original, AppLockCredential.off), isFalse);
    final saved = await store.appLockCredential();
    expect(saved.passkey, passkey);
    expect(saved.passcodeHash, hash);
    expect(await AppPasscode.verify('012345', saved.passcodeHash!), isTrue);
    expect(saved.withPasscodeHash('new-hash').passkey, passkey);
    expect(await store.replaceAppLock(saved, original), isTrue);
    expect((await store.appLockCredential()).passkey, isNull);
  });
}
