import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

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
  static final _kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 600000, bits: 256);

  static bool valid(String pin) => _digits.hasMatch(pin);

  static Future<List<int>> _derive(String pin, List<int> salt) async {
    final key = await _kdf.deriveKeyFromPassword(password: pin, nonce: salt);
    return key.extractBytes();
  }

  static Future<String> hash(String pin) async {
    if (!valid(pin)) throw ArgumentError('Use six digits.');
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final digest = await _derive(pin, salt);
    return 'v1:${base64Encode(salt)}:${base64Encode(digest)}';
  }

  static Future<bool> verify(String pin, String encoded) async {
    if (!valid(pin)) return false;
    final parts = encoded.split(':');
    if (parts.length != 3 || parts.first != 'v1') return false;
    try {
      final salt = base64Decode(parts[1]);
      final expected = base64Decode(parts[2]);
      if (salt.length != 16 || expected.length != 32) return false;
      final actual = await _derive(pin, salt);
      return Mac(actual) == Mac(expected);
    } on FormatException {
      return false;
    }
  }
}
