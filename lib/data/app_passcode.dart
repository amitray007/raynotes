import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:webcrypto/webcrypto.dart' as native;

/// The device-only record holds the lock setting, verifier and optional public
/// passkey together so changes can compare and replace the whole credential.
final class AppLockCredential {
  const AppLockCredential(this.stored);

  factory AppLockCredential.withPasskey(String hash, AppPasskey key) =>
      AppLockCredential('$_passkeyPrefix$hash|${key.credentialId}|${key.publicKey}');

  final Object? stored;
  static const off = AppLockCredential(false);
  static const device = AppLockCredential(true);
  static const _passkeyPrefix = 'passkey1|';

  bool get enabled => stored != null && stored != false;

  String? get passcodeHash => switch (stored) {
    String hash when hash.startsWith(_passkeyPrefix) => hash.split('|')[1],
    String hash => hash,
    _ => null,
  };

  AppPasskey? get passkey {
    final encoded = stored;
    if (encoded is! String || !encoded.startsWith(_passkeyPrefix)) return null;
    return switch (encoded.split('|')) {
      [_, _, final id, final key] when id.isNotEmpty && key.isNotEmpty => (
        credentialId: id,
        publicKey: key,
      ),
      _ => null,
    };
  }

  AppLockCredential withPasscodeHash(String hash) {
    final key = passkey;
    return key == null ? AppLockCredential(hash) : AppLockCredential.withPasskey(hash, key);
  }
}

typedef AppPasskey = ({String credentialId, String publicKey});

abstract final class AppPasscode {
  static final _digits = RegExp(r'^[0-9]{6}$');
  // Keep the existing work factor and verifier format. Android uses
  // BoringSSL on a worker isolate to keep this work off the UI thread.
  static const _v1Iterations = 600000;
  static const _v2Iterations = 100000;

  static bool valid(String pin) => _digits.hasMatch(pin);

  static bool needsRehash(String encoded) => encoded.startsWith('v2:');

  static Future<List<int>> _derive(String pin, List<int> salt, int iterations) async {
    if (!kIsWeb && Platform.isAndroid) {
      return compute(_deriveAndroid, (pin, salt, iterations));
    }
    final kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256);
    final key = await kdf.deriveKeyFromPassword(password: pin, nonce: salt);
    return key.extractBytes();
  }

  // BoringSSL computes both versions without blocking Android input.
  static Future<List<int>> _deriveAndroid((String, List<int>, int) input) async {
    final (pin, salt, iterations) = input;
    final key = await native.Pbkdf2SecretKey.importRawKey(utf8.encode(pin));
    return key.deriveBits(256, native.Hash.sha256, salt, iterations);
  }

  static Future<String> hash(String pin) async {
    if (!valid(pin)) throw ArgumentError('Use six digits.');
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final digest = await _derive(pin, salt, _v1Iterations);
    return 'v1:${base64Encode(salt)}:${base64Encode(digest)}';
  }

  static Future<bool> verify(String pin, String encoded) async {
    if (!valid(pin)) return false;
    final parts = encoded.split(':');
    if (parts.length != 3) return false;
    final iterations = switch (parts.first) {
      'v1' => _v1Iterations,
      'v2' => _v2Iterations,
      _ => null,
    };
    if (iterations == null) return false;
    try {
      final salt = base64Decode(parts[1]);
      final expected = base64Decode(parts[2]);
      if (salt.length != 16 || expected.length != 32) return false;
      final actual = await _derive(pin, salt, iterations);
      return Mac(actual) == Mac(expected);
    } on FormatException {
      return false;
    }
  }
}
