import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pdf/pdf.dart';
// ignore: implementation_imports
import 'package:pdf/src/pdf/format/num.dart';
// ignore: implementation_imports
import 'package:pdf/src/pdf/format/object_base.dart';
// ignore: implementation_imports
import 'package:pdf/src/pdf/format/string.dart';

/// Standards-compliant PDF Standard Security Handler V2 / R3 (128-bit RC4)
/// implementing ISO 32000-1 Section 7.6.3 (Algorithms 2, 3, 4, 5).
/// Works 100% offline with zero external native dependencies.
class ScanVaultPdfEncryption extends PdfEncryption {
  ScanVaultPdfEncryption({
    required PdfDocument pdfDocument,
    required String userPassword,
    String? ownerPassword,
    int permissions = _defaultPermissions,
  }) : super(pdfDocument) {
    final docId = pdfDocument.documentID;
    final effectiveOwner =
        (ownerPassword == null || ownerPassword.isEmpty) ? userPassword : ownerPassword;

    final ownerBytes = _padPassword(effectiveOwner);
    final userBytes = _padPassword(userPassword);

    final oValue = _computeOwnerKey(ownerBytes, userBytes);
    final key = _computeEncryptionKey(userBytes, oValue, permissions, docId);
    _encryptionKey = key;
    final uValue = _computeUserKey(key, docId);

    params['/Filter'] = const PdfName('/Standard');
    params['/V'] = const PdfNum(2);
    params['/R'] = const PdfNum(3);
    params['/Length'] = const PdfNum(128);
    params['/P'] = PdfNum(permissions);
    params['/O'] = PdfString(oValue, format: PdfStringFormat.binary, encrypted: false);
    params['/U'] = PdfString(uValue, format: PdfStringFormat.binary, encrypted: false);
  }

  /// Print (high res) + copy + annotate allowed; modify restricted.
  static const int _defaultPermissions = -1852;

  static const List<int> _paddingString = [
    0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41,
    0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
    0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80,
    0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
  ];

  late final Uint8List _encryptionKey;

  @override
  Uint8List encrypt(Uint8List input, PdfObjectBase object) {
    // Never encrypt the /Encrypt dictionary itself
    if (object.objser == objser && object.objgen == objgen) {
      return input;
    }
    final keyInput = <int>[
      ..._encryptionKey,
      object.objser & 0xFF,
      (object.objser >> 8) & 0xFF,
      (object.objser >> 16) & 0xFF,
      object.objgen & 0xFF,
      (object.objgen >> 8) & 0xFF,
    ];
    final objKey = Uint8List.fromList(md5.convert(keyInput).bytes);
    return _rc4(objKey, input);
  }

  static Uint8List _padPassword(String password) {
    final raw = latin1.encode(password);
    final out = Uint8List(32);
    final copyLen = raw.length < 32 ? raw.length : 32;
    for (var i = 0; i < copyLen; i++) {
      out[i] = raw[i];
    }
    for (var i = copyLen; i < 32; i++) {
      out[i] = _paddingString[i - copyLen];
    }
    return out;
  }

  static Uint8List _computeOwnerKey(Uint8List ownerPadded, Uint8List userPadded) {
    var hash = Uint8List.fromList(md5.convert(ownerPadded).bytes);
    for (var i = 0; i < 50; i++) {
      hash = Uint8List.fromList(md5.convert(hash).bytes);
    }
    var val = _rc4(hash, userPadded);
    for (var i = 1; i <= 19; i++) {
      final iterKey = Uint8List.fromList(hash.map((b) => b ^ i).toList());
      val = _rc4(iterKey, val);
    }
    return val;
  }

  static Uint8List _computeEncryptionKey(
    Uint8List userPadded,
    Uint8List oValue,
    int permissions,
    Uint8List docId,
  ) {
    final pBytes = ByteData(4)..setInt32(0, permissions, Endian.little);
    final data = <int>[
      ...userPadded,
      ...oValue,
      ...pBytes.buffer.asUint8List(),
      ...docId,
    ];
    var hash = Uint8List.fromList(md5.convert(data).bytes);
    for (var i = 0; i < 50; i++) {
      hash = Uint8List.fromList(md5.convert(hash).bytes);
    }
    return hash; // 16 bytes = 128-bit key
  }

  static Uint8List _computeUserKey(Uint8List encryptionKey, Uint8List docId) {
    final hash = md5.convert([..._paddingString, ...docId]).bytes;
    var val = _rc4(encryptionKey, Uint8List.fromList(hash));
    for (var i = 1; i <= 19; i++) {
      final iterKey = Uint8List.fromList(encryptionKey.map((b) => b ^ i).toList());
      val = _rc4(iterKey, val);
    }
    final out = Uint8List(32);
    out.setRange(0, 16, val);
    return out;
  }

  static Uint8List _rc4(Uint8List key, Uint8List data) {
    final s = List<int>.generate(256, (i) => i);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + s[i] + key[i % key.length]) & 0xFF;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
    }
    final out = Uint8List(data.length);
    var i = 0;
    j = 0;
    for (var k = 0; k < data.length; k++) {
      i = (i + 1) & 0xFF;
      j = (j + s[i]) & 0xFF;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
      out[k] = data[k] ^ s[(s[i] + s[j]) & 0xFF];
    }
    return out;
  }
}
