import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;
import 'package:scanvault/core/image_processing/cv_engine.dart';
import 'package:scanvault/core/image_processing/image_filters.dart';
import 'package:scanvault/core/image_processing/stitch_service.dart';
import 'package:scanvault/core/models/annotation_item.dart';
import 'package:scanvault/core/models/scan_document.dart';
import 'package:scanvault/core/models/scan_page.dart';
import 'package:scanvault/features/pdf_tools/services/pdf_encryption.dart';
import 'package:scanvault/features/pdf_tools/services/pdf_export_service.dart';
import 'package:scanvault/features/security/services/backup_crypto.dart';

Uint8List _makeSyntheticDocumentPng() {
  final canvas = img.Image(width: 400, height: 500);
  // Dark wooden desk background
  img.fill(canvas, color: img.ColorRgb8(45, 38, 32));
  // Bright white page rectangle inset inside the frame
  img.fillRect(
    canvas,
    x1: 60,
    y1: 50,
    x2: 340,
    y2: 450,
    color: img.ColorRgb8(248, 248, 245),
  );
  // Dark mock text lines
  for (var y = 110; y < 380; y += 30) {
    img.fillRect(
      canvas,
      x1: 90,
      y1: y,
      x2: 310,
      y2: y + 6,
      color: img.ColorRgb8(30, 30, 30),
    );
  }
  return Uint8List.fromList(img.encodePng(canvas));
}

Uint8List _makeSyntheticLumaBuffer(int width, int height) {
  final luma = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final inside = x >= width * 0.16 &&
          x <= width * 0.84 &&
          y >= height * 0.12 &&
          y <= height * 0.88;
      luma[y * width + x] = inside ? 240 : 35;
    }
  }
  return luma;
}

void main() {
  group('CvEngine', () {
    test('orders arbitrary 4 corners clockwise TL, TR, BR, BL', () {
      final unordered = [
        const Offset(0.9, 0.9),
        const Offset(0.1, 0.9),
        const Offset(0.9, 0.1),
        const Offset(0.1, 0.1),
      ];
      final ordered = CvEngine.orderCorners(unordered);
      expect(ordered[0], const Offset(0.1, 0.1));
      expect(ordered[1], const Offset(0.9, 0.1));
      expect(ordered[2], const Offset(0.9, 0.9));
      expect(ordered[3], const Offset(0.1, 0.9));
    });

    test('detects white document quad on dark background and warps it', () {
      final decoded = img.decodeImage(_makeSyntheticDocumentPng())!;
      final corners = CvEngine.detectDocumentCorners(decoded);
      expect(corners.length, 4);
      expect(corners[0].dx, lessThan(0.3));
      expect(corners[0].dy, lessThan(0.3));
      expect(corners[2].dx, greaterThan(0.7));
      expect(corners[2].dy, greaterThan(0.7));

      final warped = CvEngine.perspectiveWarp(decoded, corners);
      expect(warped.width, greaterThan(200));
      expect(warped.height, greaterThan(250));
    });

    test('detects document quad directly from live camera luma plane', () {
      final luma = _makeSyntheticLumaBuffer(200, 240);
      final corners = CvEngine.detectDocumentCornersFromLuma(luma, 200, 240);
      expect(corners, isNotNull);
      expect(corners!.length, 4);
      expect(CvEngine.cornersAreClose(corners, corners), isTrue);
      expect(
        CvEngine.cornersAreClose(corners, CvEngine.fullCorners, threshold: 0.02),
        isFalse,
      );
    });

    test('estimates near-zero skew angle for straight horizontal text lines', () {
      final decoded = img.decodeImage(_makeSyntheticDocumentPng())!;
      final angle = CvEngine.estimateSkewAngle(decoded);
      expect(angle.abs(), lessThanOrEqualTo(1.5));
    });
  });

  group('ImageFilters', () {
    test('applies every classic filter cleanly', () {
      final src = _makeSyntheticDocumentPng();
      for (final filter in DocumentFilter.values) {
        final res = ImageFilters.processSync(
          ImageProcessRequest(
            sourceBytes: src,
            filter: filter,
            brightness: 0.05,
            contrast: 0.05,
            sharpness: 0.2,
          ),
        );
        expect(res.bytes, isNotEmpty, reason: 'Failed for $filter');
        expect(res.width, greaterThan(0));
        expect(res.height, greaterThan(0));
      }
    });
  });

  group('StitchService', () {
    test('splits a book spread into left and right pages', () async {
      final spread = _makeSyntheticDocumentPng();
      final split = await StitchService.splitBookSpread(spread, splitRatio: 0.5);
      final leftImg = img.decodeImage(split.left)!;
      final rightImg = img.decodeImage(split.right)!;
      expect(leftImg.width, 200);
      expect(rightImg.width, 200);
      expect(leftImg.height, 500);
      expect(rightImg.height, 500);
    });

    test('stitches front and back ID card onto A4 canvas', () async {
      final card = _makeSyntheticDocumentPng();
      final a4 = await StitchService.stitchIdCardToA4(card, card);
      final decoded = img.decodeImage(a4)!;
      expect(decoded.width, 1240);
      expect(decoded.height, 1754);
    });
  });

  group('Annotations', () {
    test('serializes solidRedact annotation round-trip', () {
      const item = AnnotationItem(
        id: 'r1',
        type: AnnotationType.solidRedact,
        points: [Offset(0.1, 0.2), Offset(0.5, 0.4)],
        colorValue: 0xFF000000,
      );
      final encoded = AnnotationItem.encodeList([item]);
      final decoded = AnnotationItem.decodeList(encoded);
      expect(decoded.length, 1);
      expect(decoded.first.type, AnnotationType.solidRedact);
      expect(decoded.first.points.length, 2);
      expect(decoded.first.colorValue, 0xFF000000);
    });
  });

  group('PdfExportService & Encryption', () {
    test('parses complex page ranges safely', () {
      expect(
        PdfExportService.parsePageRanges('1-3, 5, 99, 2, 7-6', 8),
        [0, 1, 2, 4, 5, 6],
      );
    });

    test('generates PDF with ISO 32000-1 V2/R3 /Encrypt dictionary', () async {
      final pdf = pw.Document();
      pdf.document.encryption = ScanVaultPdfEncryption(
        pdfDocument: pdf.document,
        userPassword: 'secret',
      );
      pdf.addPage(
        pw.Page(
          build: (_) => pw.Center(child: pw.Text('Encrypted ScanVault PDF')),
        ),
      );
      final bytes = await pdf.save();
      final text = latin1.decode(bytes);
      expect(text.contains('/Encrypt'), isTrue);
      expect(text.contains('/Standard'), isTrue);
      expect(text.contains('/V 2'), isTrue);
      expect(text.contains('/R 3'), isTrue);
    });

    test('compresses PDF under target byte size', () async {
      final now = DateTime.now();
      final doc = ScanDocument(
        id: 'd1',
        title: 'Target Size Test',
        createdAt: now,
        updatedAt: now,
      );
      final page = _makeSyntheticDocumentPng();
      final result = await PdfExportService.generatePdfUnderTargetSize(
        doc,
        maxBytes: 120 * 1024,
        rawPageImages: [page, page],
      );
      expect(result.reachedTarget, isTrue);
      expect(result.sizeBytes, lessThanOrEqualTo(120 * 1024));
    });
  });

  group('BackupCrypto (AES-256-GCM)', () {
    test('encrypts and decrypts archive bytes and rejects wrong password', () {
      final payload = Uint8List.fromList(utf8.encode('ScanVault offline DB backup payload'));
      final encrypted = BackupCrypto.encrypt(payload, 'hunter2-vault');
      expect(BackupCrypto.isEncrypted(encrypted), isTrue);
      expect(encrypted, isNot(equals(payload)));

      final decrypted = BackupCrypto.decrypt(encrypted, 'hunter2-vault');
      expect(decrypted, equals(payload));

      expect(
        () => BackupCrypto.decrypt(encrypted, 'wrong-password'),
        throwsA(isA<WrongBackupPasswordException>()),
      );
    });
  });
}
