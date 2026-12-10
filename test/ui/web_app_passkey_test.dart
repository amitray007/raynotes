@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/platform/app_passkey_web.dart';
import 'package:web/web.dart' as web;

void main() {
  test('passkeys require an available user-verifying platform authenticator', () async {
    final credential = web.window['PublicKeyCredential'];
    const method = 'isUserVerifyingPlatformAuthenticatorAvailable';
    final previous = credential[method];
    addTearDown(() => credential[method] = previous);

    void respond(bool available) {
      credential[method] = (() => Future.value(available.toJS).toJS).toJS;
    }

    respond(false);
    expect(await webPasskeyAvailable(), isFalse);
    respond(true);
    expect(await webPasskeyAvailable(), isTrue);
  });
}
