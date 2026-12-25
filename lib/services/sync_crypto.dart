import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;

const String kSyncPairingAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const int kSyncPairingCodeLength = 8;
const int kSyncPbkdf2Iterations = 4096;

class SyncRoomCredentials {
  final String roomId;
  final String writeToken;
  final String masterKey;

  const SyncRoomCredentials({
    required this.roomId,
    required this.writeToken,
    required this.masterKey,
  });

  Map<String, dynamic> toJson() => {
        'v': 1,
        'roomId': roomId,
        'writeToken': writeToken,
        'masterKey': masterKey,
      };
}

class SyncPairingDerived {
  final String normalizedCode;
  final String pairingId;
  final String wrapMasterHex;

  const SyncPairingDerived({
    required this.normalizedCode,
    required this.pairingId,
    required this.wrapMasterHex,
  });
}

class SyncCrypto {
  static final Random _secureRandom = Random.secure();

  static Uint8List secureRandomBytes(int length) {
    if (length <= 0) {
      throw ArgumentError.value(length, 'length', 'Panjang byte acak tidak valid');
    }
    final out = Uint8List(length);
    for (int i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  static String bytesToHex(Uint8List bytes) {
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  static Uint8List hexToBytes(String hex) {
    final clean = hex.trim().toLowerCase();
    if (clean.length % 2 != 0 || !RegExp(r'^[0-9a-f]*$').hasMatch(clean)) {
      throw const FormatException('Hex tidak valid');
    }
    final out = Uint8List(clean.length ~/ 2);
    for (int i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static bool _constantTimeEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static String sha256Hex(String value) {
    return sha256.convert(utf8.encode(value)).toString().toLowerCase();
  }

  /// RFC 2898 PBKDF2-HMAC-SHA256 matching Node `crypto.pbkdf2Sync(..., 'sha256')` and RN CryptoJS.
  static Uint8List pbkdf2HmacSha256({
    required Uint8List password,
    required Uint8List salt,
    required int iterations,
    required int dkLen,
  }) {
    final hmac = Hmac(sha256, password);
    const hashLen = 32;
    final blocks = (dkLen + hashLen - 1) ~/ hashLen;
    final derived = BytesBuilder(copy: false);

    for (int blockIndex = 1; blockIndex <= blocks; blockIndex++) {
      final saltBlock = BytesBuilder(copy: false)
        ..add(salt)
        ..add([
          (blockIndex >> 24) & 0xff,
          (blockIndex >> 16) & 0xff,
          (blockIndex >> 8) & 0xff,
          blockIndex & 0xff,
        ]);
      var u = Uint8List.fromList(hmac.convert(saltBlock.takeBytes()).bytes);
      final t = Uint8List.fromList(u);

      for (int iter = 1; iter < iterations; iter++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (int j = 0; j < hashLen; j++) {
          t[j] ^= u[j];
        }
      }
      derived.add(t);
    }

    return Uint8List.fromList(derived.takeBytes().sublist(0, dkLen));
  }

  static (Uint8List encKey, Uint8List macKey) _deriveSubkeys(Uint8List masterKeyBytes) {
    if (masterKeyBytes.length != 32) {
      throw const FormatException('Kunci enkripsi harus 32 byte');
    }
    final hmac = Hmac(sha256, masterKeyBytes);
    final encKey = Uint8List.fromList(
      hmac.convert(utf8.encode('aniflix-sync-v1:enc')).bytes,
    );
    final macKey = Uint8List.fromList(
      hmac.convert(utf8.encode('aniflix-sync-v1:mac')).bytes,
    );
    return (encKey, macKey);
  }

  static String normalizePairingCode(String raw) {
    final cleaned = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (cleaned.length != kSyncPairingCodeLength) {
      throw const FormatException('Kode pairing harus terdiri dari 8 karakter');
    }
    for (int i = 0; i < cleaned.length; i++) {
      if (!kSyncPairingAlphabet.contains(cleaned[i])) {
        throw const FormatException('Kode pairing memuat karakter yang tidak didukung');
      }
    }
    return cleaned;
  }

  static String formatPairingCode(String raw) {
    final cleaned = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final clipped = cleaned.length > kSyncPairingCodeLength
        ? cleaned.substring(0, kSyncPairingCodeLength)
        : cleaned;
    if (clipped.length <= 4) return clipped;
    return '${clipped.substring(0, 4)}-${clipped.substring(4)}';
  }

  static String generatePairingCode() {
    // 32-char alphabet divides 256 evenly so masking with 0x1f avoids modulo bias.
    final bytes = secureRandomBytes(kSyncPairingCodeLength);
    final buf = StringBuffer();
    for (int i = 0; i < kSyncPairingCodeLength; i++) {
      buf.write(kSyncPairingAlphabet[bytes[i] & 0x1f]);
    }
    return buf.toString();
  }

  static SyncPairingDerived derivePairingIdAndWrapKey(String rawCode) {
    final normalizedCode = normalizePairingCode(rawCode);
    final pairingId = sha256Hex('aniflix-sync-v1:pair-id:$normalizedCode');
    final salt = Uint8List.fromList(utf8.encode('aniflix-sync-v1:pair-salt:$pairingId'));
    final wrapMaster = pbkdf2HmacSha256(
      password: Uint8List.fromList(utf8.encode('aniflix-sync-v1:pair-wrap:$normalizedCode')),
      salt: salt,
      iterations: kSyncPbkdf2Iterations,
      dkLen: 32,
    );
    return SyncPairingDerived(
      normalizedCode: normalizedCode,
      pairingId: pairingId,
      wrapMasterHex: bytesToHex(wrapMaster),
    );
  }

  static SyncRoomCredentials generateRoomCredentials() {
    return SyncRoomCredentials(
      roomId: bytesToHex(secureRandomBytes(16)),
      writeToken: bytesToHex(secureRandomBytes(32)),
      masterKey: bytesToHex(secureRandomBytes(32)),
    );
  }

  static String encryptEnvelope(
    String plaintextUtf8,
    String keyHex,
    String aadString, {
    Uint8List? optionalIvBytes,
  }) {
    final (encKey, macKey) = _deriveSubkeys(hexToBytes(keyHex));
    final ivBytes = optionalIvBytes != null
        ? Uint8List.fromList(optionalIvBytes)
        : secureRandomBytes(16);
    if (ivBytes.length != 16) {
      throw const FormatException('IV harus 16 byte');
    }

    final encrypter = enc.Encrypter(
      enc.AES(enc.Key(encKey), mode: enc.AESMode.cbc, padding: 'PKCS7'),
    );
    final encrypted = encrypter.encryptBytes(
      utf8.encode(plaintextUtf8),
      iv: enc.IV(ivBytes),
    );
    final ctBytes = encrypted.bytes;

    final macInput = BytesBuilder(copy: false)
      ..add(utf8.encode('v1|$aadString|'))
      ..add(ivBytes)
      ..add(ctBytes);
    final tagBytes = Uint8List.fromList(
      Hmac(sha256, macKey).convert(macInput.takeBytes()).bytes,
    );

    return jsonEncode({
      'v': 1,
      'alg': 'A256CBC-HS256',
      'iv': base64Encode(ivBytes),
      'ct': base64Encode(ctBytes),
      'tag': base64Encode(tagBytes),
    });
  }

  static String decryptEnvelope(
    String envelopeJson,
    String keyHex,
    String aadString,
  ) {
    final dynamic parsed = jsonDecode(envelopeJson);
    if (parsed is! Map) {
      throw const FormatException('Struktur data terenkripsi tidak valid');
    }
    if (parsed['v'] != 1 ||
        parsed['alg'] != 'A256CBC-HS256' ||
        parsed['iv'] is! String ||
        parsed['ct'] is! String ||
        parsed['tag'] is! String) {
      throw const FormatException('Header data terenkripsi tidak dikenali');
    }

    final ivBytes = base64Decode(parsed['iv'] as String);
    final ctBytes = base64Decode(parsed['ct'] as String);
    final tagBytes = base64Decode(parsed['tag'] as String);

    if (ivBytes.length != 16 ||
        tagBytes.length != 32 ||
        ctBytes.length < 16 ||
        ctBytes.length % 16 != 0) {
      throw const FormatException('Ukuran blok data terenkripsi tidak valid');
    }

    final (encKey, macKey) = _deriveSubkeys(hexToBytes(keyHex));
    final macInput = BytesBuilder(copy: false)
      ..add(utf8.encode('v1|$aadString|'))
      ..add(ivBytes)
      ..add(ctBytes);
    final expectedTag = Uint8List.fromList(
      Hmac(sha256, macKey).convert(macInput.takeBytes()).bytes,
    );

    // Verify HMAC before decrypting to reject tampered or corrupted payloads cleanly.
    if (!_constantTimeEqual(expectedTag, tagBytes)) {
      throw const FormatException('Verifikasi integritas data gagal');
    }

    final encrypter = enc.Encrypter(
      enc.AES(enc.Key(encKey), mode: enc.AESMode.cbc, padding: 'PKCS7'),
    );
    final decryptedBytes = encrypter.decryptBytes(
      enc.Encrypted(ctBytes),
      iv: enc.IV(ivBytes),
    );
    return utf8.decode(decryptedBytes);
  }

  static ({String pairingId, String wrappedSecret}) wrapRoomCredentials(
    SyncRoomCredentials creds,
    String rawCode,
  ) {
    final derived = derivePairingIdAndWrapKey(rawCode);
    final wrappedSecret = encryptEnvelope(
      jsonEncode(creds.toJson()),
      derived.wrapMasterHex,
      derived.pairingId,
    );
    return (pairingId: derived.pairingId, wrappedSecret: wrappedSecret);
  }

  static SyncRoomCredentials unwrapRoomCredentials(
    String wrappedSecret,
    String rawCode,
  ) {
    final derived = derivePairingIdAndWrapKey(rawCode);
    final plaintext = decryptEnvelope(
      wrappedSecret,
      derived.wrapMasterHex,
      derived.pairingId,
    );
    final dynamic parsed = jsonDecode(plaintext);
    if (parsed is! Map ||
        parsed['v'] != 1 ||
        parsed['roomId'] is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(parsed['roomId'] as String) ||
        parsed['writeToken'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(parsed['writeToken'] as String) ||
        parsed['masterKey'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(parsed['masterKey'] as String)) {
      throw const FormatException('Kredensial ruang sync tidak valid');
    }
    return SyncRoomCredentials(
      roomId: parsed['roomId'] as String,
      writeToken: parsed['writeToken'] as String,
      masterKey: parsed['masterKey'] as String,
    );
  }
}
