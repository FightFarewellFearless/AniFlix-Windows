import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;

/// Decrypts payloads encrypted with `CryptoJS.AES.encrypt(plaintext, passphrase)`
/// using OpenSSL `Salted__` format + EVP_BytesToKey (MD5) + AES-256-CBC (PKCS7).
class CryptoJsDecrypt {
  static String decrypt(String encryptedBase64, String passphrase) {
    final encryptedBytes = base64.decode(encryptedBase64.trim());
    if (encryptedBytes.length < 16) {
      throw const FormatException('Encrypted payload too short');
    }

    final header = utf8.decode(encryptedBytes.sublist(0, 8), allowMalformed: true);
    if (header != 'Salted__') {
      throw const FormatException('Missing OpenSSL Salted__ header');
    }

    final salt = encryptedBytes.sublist(8, 16);
    final ciphertext = encryptedBytes.sublist(16);

    final keyAndIv = _evpBytesToKey(
      passphraseBytes: Uint8List.fromList(utf8.encode(passphrase)),
      salt: salt,
      keyLen: 32,
      ivLen: 16,
    );

    final key = enc.Key(keyAndIv.sublist(0, 32));
    final iv = enc.IV(keyAndIv.sublist(32, 48));

    final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
    return encrypter.decrypt(enc.Encrypted(ciphertext), iv: iv);
  }

  static Uint8List _evpBytesToKey({
    required Uint8List passphraseBytes,
    required Uint8List salt,
    required int keyLen,
    required int ivLen,
  }) {
    final totalLen = keyLen + ivLen;
    final derived = BytesBuilder();
    Uint8List? prev;

    while (derived.length < totalLen) {
      final input = BytesBuilder();
      if (prev != null) {
        input.add(prev);
      }
      input.add(passphraseBytes);
      input.add(salt);
      final digest = Uint8List.fromList(md5.convert(input.toBytes()).bytes);
      derived.add(digest);
      prev = digest;
    }

    return Uint8List.fromList(derived.toBytes().sublist(0, totalLen));
  }
}
