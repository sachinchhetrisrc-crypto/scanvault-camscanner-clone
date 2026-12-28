import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

class WrongBackupPasswordException implements Exception {
  const WrongBackupPasswordException();

  @override
  String toString() => 'Incorrect backup password or corrupted archive.';
}

/// Authenticated offline archive encryption using PBKDF2-HMAC-SHA256
/// (100,000 iterations) + AES-256-GCM.
///
/// Binary layout:
/// [0..5]   ASCII magic "SVENC1" (6 bytes)
/// [6..21]  Random salt (16 bytes)
/// [22..33] Random GCM nonce (12 bytes)
/// [34..]   AES-256-GCM ciphertext || 16-byte authentication tag
class BackupCrypto {
  BackupCrypto._();

  static final List<int> _magic = ascii.encode('SVENC1');
  static const int _saltLen = 16;
  static const int _nonceLen = 12;
  static const int _keyLen = 32; // AES-256
  static const int _tagBits = 128;
  static const int _pbkdf2Iterations = 100000;

  static bool isEncrypted(Uint8List data) {
    if (data.length < _magic.length + _saltLen + _nonceLen + 16) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (data[i] != _magic[i]) return false;
    }
    return true;
  }

  static Uint8List encrypt(Uint8List plaintext, String password) {
    final rng = Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(_saltLen, (_) => rng.nextInt(256)),
    );
    final nonce = Uint8List.fromList(
      List<int>.generate(_nonceLen, (_) => rng.nextInt(256)),
    );
    final key = _deriveKey(password, salt);

    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(KeyParameter(key), _tagBits, nonce, Uint8List.fromList(_magic)),
      );
    final ciphertext = cipher.process(plaintext);

    final out = BytesBuilder(copy: false)
      ..add(_magic)
      ..add(salt)
      ..add(nonce)
      ..add(ciphertext);
    return out.toBytes();
  }

  static Uint8List decrypt(Uint8List envelope, String password) {
    if (!isEncrypted(envelope)) {
      throw const FormatException('Not a valid encrypted ScanVault backup.');
    }
    final saltStart = _magic.length;
    final nonceStart = saltStart + _saltLen;
    final ctStart = nonceStart + _nonceLen;

    final salt = envelope.sublist(saltStart, nonceStart);
    final nonce = envelope.sublist(nonceStart, ctStart);
    final ciphertext = envelope.sublist(ctStart);

    final key = _deriveKey(password, salt);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(KeyParameter(key), _tagBits, nonce, Uint8List.fromList(_magic)),
      );
    try {
      return cipher.process(ciphertext);
    } on InvalidCipherTextException {
      throw const WrongBackupPasswordException();
    }
  }

  static Uint8List _deriveKey(String password, Uint8List salt) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, _pbkdf2Iterations, _keyLen));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }
}
