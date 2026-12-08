import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:webcrypto/webcrypto.dart' as native;

/// Existing installations store a boolean. A passcode replaces that value in
/// the same device-only record, so enabling or changing it takes one write.
final class AppLockCredential {
  const AppLockCredential(this.stored);
  final Object? stored;
  static const off = AppLockCredential(false);
  static const device = AppLockCredential(true);

  bool get enabled => stored != null && stored != false;
  String? get passcodeHash => switch (stored) {
    String hash => hash,
    _ => null,
  };
}

abstract final class AppPasscode {
  static final _digits = RegExp(r'^[0-9]{6}$');
  static const _v1Iterations = 600000;
  static const _v2Iterations = 100000;
  static bool get _useV2 => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool valid(String pin) => _digits.hasMatch(pin);

  static bool needsRehash(String encoded) => _useV2 && encoded.startsWith('v1:');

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
    final useV2 = _useV2;
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final digest = await _derive(pin, salt, useV2 ? _v2Iterations : _v1Iterations);
    return '${useV2 ? 'v2' : 'v1'}:${base64Encode(salt)}:${base64Encode(digest)}';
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
