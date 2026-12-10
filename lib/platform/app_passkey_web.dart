import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';
import 'dart:typed_data';

import 'package:web/web.dart' as web;
import 'package:webcrypto/webcrypto.dart';

import '../data/app_passcode.dart';

const _timeout = 60000;
const _es256 = -7;

Future<bool> webPasskeyAvailable() async {
  if (!web.window.isSecureContext || !web.window.navigator.has('credentials')) return false;
  if (!web.window.has('PublicKeyCredential') ||
      !web.window.has('AuthenticatorAttestationResponse')) {
    return false;
  }
  final attestation = web.window['AuthenticatorAttestationResponse'];
  if (!attestation.isA<JSObject>()) return false;
  final prototype = attestation['prototype'] as JSObject;
  if (!prototype.has('getPublicKey')) return false;
  try {
    return (await web.PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable().toDart)
        .toDart;
  } catch (_) {
    return false;
  }
}

Future<AppPasskey?> createWebPasskey() async {
  try {
    final challenge = _nonce();
    final result = await web.window.navigator.credentials
        .create(
          web.CredentialCreationOptions(
            publicKey: web.PublicKeyCredentialCreationOptions(
              challenge: challenge.toJS,
              rp: web.PublicKeyCredentialRpEntity(
                name: 'Raynotes',
                id: web.window.location.hostname,
              ),
              user: web.PublicKeyCredentialUserEntity(
                id: _nonce().toJS,
                name: 'Raynotes',
                displayName: 'Raynotes',
              ),
              pubKeyCredParams: [web.PublicKeyCredentialParameters(type: 'public-key', alg: _es256)]
                  .toJS,
              timeout: _timeout,
              authenticatorSelection: web.AuthenticatorSelectionCriteria(
                authenticatorAttachment: 'platform',
                residentKey: 'required',
                requireResidentKey: true,
                userVerification: 'required',
              ),
              attestation: 'none',
            ),
          ),
        )
        .toDart;
    if (!result.isA<web.PublicKeyCredential>()) return null;
    final credential = result as web.PublicKeyCredential;
    final response = credential.response as web.AuthenticatorAttestationResponse;
    if (!_clientDataMatches(
      response.clientDataJSON.toDart.asUint8List(),
      'webauthn.create',
      challenge,
    )) {
      return null;
    }
    final publicKey = response.getPublicKey();
    if (publicKey == null || response.getPublicKeyAlgorithm() != _es256) return null;
    final spki = publicKey.toDart.asUint8List();
    await EcdsaPublicKey.importSpkiKey(spki, EllipticCurve.p256);
    return (
      credentialId: base64UrlEncode(credential.rawId.toDart.asUint8List()),
      publicKey: base64Encode(spki),
    );
  } catch (_) {
    return null;
  }
}

Future<bool> verifyWebPasskey(AppPasskey key) async {
  try {
    final challenge = _nonce();
    final rpId = web.window.location.hostname;
    final result = await web.window.navigator.credentials
        .get(
          web.CredentialRequestOptions(
            publicKey: web.PublicKeyCredentialRequestOptions(
              challenge: challenge.toJS,
              rpId: rpId,
              allowCredentials: [
                web.PublicKeyCredentialDescriptor(
                  type: 'public-key',
                  id: base64Url.decode(key.credentialId).toJS,
                  transports: ['internal'.toJS].toJS,
                ),
              ].toJS,
              timeout: _timeout,
              userVerification: 'required',
            ),
          ),
        )
        .toDart;
    if (!result.isA<web.PublicKeyCredential>()) return false;
    final credential = result as web.PublicKeyCredential;
    if (base64UrlEncode(credential.rawId.toDart.asUint8List()) != key.credentialId) return false;
    final response = credential.response as web.AuthenticatorAssertionResponse;
    final clientData = response.clientDataJSON.toDart.asUint8List();
    final authData = response.authenticatorData.toDart.asUint8List();
    if (!_clientDataMatches(clientData, 'webauthn.get', challenge)) return false;
    if (!await _authenticatorDataMatches(authData, rpId)) return false;

    final data = BytesBuilder(copy: false)
      ..add(authData)
      ..add(await Hash.sha256.digestBytes(clientData));
    final publicKey = await EcdsaPublicKey.importSpkiKey(
      base64Decode(key.publicKey),
      EllipticCurve.p256,
    );
    final signature = _rawEs256Signature(response.signature.toDart.asUint8List());
    return await publicKey.verifyBytes(signature, data.takeBytes(), Hash.sha256);
  } catch (_) {
    return false;
  }
}

Uint8List _nonce() {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
}

bool _clientDataMatches(Uint8List raw, String type, Uint8List challenge) {
  final data = jsonDecode(utf8.decode(raw));
  return data is Map &&
      data['type'] == type &&
      data['challenge'] == base64UrlEncode(challenge).replaceAll('=', '') &&
      data['origin'] == web.window.location.origin &&
      data['crossOrigin'] != true;
}

Future<bool> _authenticatorDataMatches(Uint8List data, String rpId) async {
  // Authenticator data starts with the RP ID hash and the presence/verification flags.
  if (data.length < 37 || (data[32] & 0x05) != 0x05) return false;
  final rpHash = await Hash.sha256.digestBytes(utf8.encode(rpId));
  for (var index = 0; index < rpHash.length; index++) {
    if (data[index] != rpHash[index]) return false;
  }
  return true;
}

// WebAuthn sends a DER sequence of two integers. Web Crypto expects 32-byte R and S.
Uint8List _rawEs256Signature(Uint8List encoded) {
  if (encoded.length < 8 ||
      encoded.length > 72 ||
      encoded[0] != 0x30 ||
      encoded[1] != encoded.length - 2) {
    throw const FormatException('Invalid ES256 signature');
  }
  var cursor = 2;
  final raw = Uint8List(64);
  for (final end in [32, 64]) {
    if (cursor + 2 > encoded.length || encoded[cursor++] != 0x02) {
      throw const FormatException('Invalid ES256 integer');
    }
    final length = encoded[cursor++];
    final next = cursor + length;
    if (length < 1 || length > 33 || next > encoded.length || encoded[cursor] >= 0x80) {
      throw const FormatException('Invalid ES256 integer length');
    }
    if (length > 1 && encoded[cursor] == 0) {
      if (encoded[cursor + 1] < 0x80) throw const FormatException('Invalid ES256 integer padding');
      cursor++;
    }
    if (next - cursor > 32) throw const FormatException('Invalid ES256 integer length');
    raw.setRange(end - (next - cursor), end, encoded, cursor);
    cursor = next;
  }
  if (cursor != encoded.length) throw const FormatException('Invalid ES256 signature size');
  return raw;
}
