import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;
import 'package:scanvault/core/image_processing/cv_engine.dart';
import 'package:scanvault/core/image_processing/image_filters.dart';
import 'package:scanvault/core/image_processing/stitch_service.dart';
import 'package:scanvault/core/models/annotation_item.dart';
import 'package:scanvault/core/models/page_setup.dart';
import 'package:scanvault/core/models/scan_document.dart';
import 'package:scanvault/core/models/scan_page.dart';
import 'package:scanvault/features/editor/services/template_page_service.dart';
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

  group('v1.3.0 Features', () {
    test('smoothCorners interpolates EMA between previous and next quads', () {
      final smoothed = CvEngine.smoothCorners(
        const [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)],
        const [Offset(0.2, 0.2), Offset(0.8, 0.2), Offset(0.8, 0.8), Offset(0.2, 0.8)],
        alpha: 0.5,
      );
      expect(smoothed[0].dx, closeTo(0.1, 1e-6));
      expect(smoothed[0].dy, closeTo(0.1, 1e-6));
      expect(smoothed[2].dx, closeTo(0.9, 1e-6));
    });

    test('serializes stamp annotation round-trip', () {
      const stamp = AnnotationItem(
        id: 'st1',
        type: AnnotationType.stamp,
        text: 'APPROVED',
        colorValue: 0xFF00897B,
        position: Offset(0.5, 0.3),
        rotation: -0.2,
      );
      final decoded = AnnotationItem.decodeList(AnnotationItem.encodeList([stamp]));
      expect(decoded.first.type, AnnotationType.stamp);
      expect(decoded.first.text, 'APPROVED');
      expect(decoded.first.colorValue, 0xFF00897B);
    });

    test('generates printable A4 ruled and dotted note template pages', () async {
      final ruled = await TemplatePageService.generatePageBytes(NoteTemplate.ruled);
      final imgRuled = img.decodeImage(ruled)!;
      expect(imgRuled.width, 1240);
      expect(imgRuled.height, 1754);

      final dotted = await TemplatePageService.generatePageBytes(NoteTemplate.dotted);
      final imgDotted = img.decodeImage(dotted)!;
      expect(imgDotted.width, 1240);
    });

    test('exports 4-up PDF sheet with cut guides and custom metadata', () async {
      final now = DateTime.now();
      final doc = ScanDocument(
        id: 'nup1',
        title: 'N-Up Test',
        pageSetup: const PageSetup(
          pagesPerSheet: PagesPerSheet.four,
          showCutGuides: true,
          showPageNumbers: true,
        ),
        createdAt: now,
        updatedAt: now,
      );
      final page = _makeSyntheticDocumentPng();
      final pdfBytes = await PdfExportService.generatePdfBytes(
        doc,
        author: 'ScanVault QA',
        subject: '4-Up Sheet Verification',
        keywords: 'offline,nup,test',
        rawPageImages: [page, page, page, page],
      );
      expect(pdfBytes, isNotEmpty);
      final raw = latin1.decode(pdfBytes);
      expect(raw.contains('ScanVault QA'), isTrue);
      expect(raw.contains('4-Up Sheet Verification'), isTrue);
    });
  });

  group('Real-World Edge Detection Stress Tests', () {
    bool pointInQuad(double x, double y, List<Offset> q) {
      var inside = false;
      for (var i = 0, j = q.length - 1; i < q.length; j = i++) {
        final xi = q[i].dx, yi = q[i].dy;
        final xj = q[j].dx, yj = q[j].dy;
        final intersect = ((yi > y) != (yj > y)) &&
            (x < (xj - xi) * (y - yi) / (yj - yi) + xi);
        if (intersect) inside = !inside;
      }
      return inside;
    }

    double maxCornerError(List<Offset> got, List<Offset> expected) {
      double worst = 0;
      for (var i = 0; i < 4; i++) {
        final d = (got[i] - expected[i]).distance;
        if (d > worst) worst = d;
      }
      return worst;
    }

    test('detects tilted perspective trapezoid accurately', () {
      const w = 400, h = 500;
      final expected = [
        const Offset(0.24, 0.14),
        const Offset(0.78, 0.18),
        const Offset(0.86, 0.86),
        const Offset(0.14, 0.80),
      ];
      final expectedPx = expected.map((p) => Offset(p.dx * w, p.dy * h)).toList();
      final canvas = img.Image(width: w, height: h);
      img.fill(canvas, color: img.ColorRgb8(55, 50, 48));
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (pointInQuad(x.toDouble(), y.toDouble(), expectedPx)) {
            canvas.setPixelRgb(x, y, 245, 245, 242);
          }
        }
      }
      // Dense mock text inside trapezoid
      for (var y = 130; y < 370; y += 18) {
        for (var x = 120; x < 290; x++) {
          if (pointInQuad(x.toDouble(), y.toDouble(), expectedPx)) {
            canvas.setPixelRgb(x, y, 30, 30, 30);
            canvas.setPixelRgb(x, y + 1, 30, 30, 30);
          }
        }
      }
      final res = CvEngine.detectDocumentCornersDetailed(canvas);
      expect(res.found, isTrue);
      expect(maxCornerError(res.corners, expected), lessThan(0.05));
    });

    test('detects pale paper on warm wood desk with similar brightness', () {
      const w = 400, h = 500;
      final expected = [
        const Offset(0.15, 0.12),
        const Offset(0.85, 0.12),
        const Offset(0.85, 0.88),
        const Offset(0.15, 0.88),
      ];
      final canvas = img.Image(width: w, height: h);
      // Warm amber/wood desk luminance ~= 190
      img.fill(canvas, color: img.ColorRgb8(225, 185, 125));
      // Cool crisp off-white paper luminance ~= 196 (only 6 gray levels brighter!)
      img.fillRect(
        canvas,
        x1: 60,
        y1: 60,
        x2: 340,
        y2: 440,
        color: img.ColorRgb8(190, 198, 206),
      );
      final res = CvEngine.detectDocumentCornersDetailed(canvas);
      expect(res.found, isTrue);
      expect(maxCornerError(res.corners, expected), lessThan(0.05));
    });

    test('detects white paper with heavy diagonal shadow across half the page', () {
      const w = 400, h = 500;
      final expected = [
        const Offset(0.18, 0.14),
        const Offset(0.82, 0.14),
        const Offset(0.82, 0.86),
        const Offset(0.18, 0.86),
      ];
      final canvas = img.Image(width: w, height: h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final inShadow = (x * 0.8 + y) > 420;
          final shade = inShadow ? 0.45 : 1.0;
          final inPage = x >= 72 && x <= 328 && y >= 70 && y <= 430;
          final baseR = inPage ? 245 : 80;
          final baseG = inPage ? 245 : 70;
          final baseB = inPage ? 242 : 62;
          canvas.setPixelRgb(
            x,
            y,
            (baseR * shade).round(),
            (baseG * shade).round(),
            (baseB * shade).round(),
          );
        }
      }
      final res = CvEngine.detectDocumentCornersDetailed(canvas);
      expect(res.found, isTrue);
      expect(maxCornerError(res.corners, expected), lessThan(0.06));
    });

    test('handles BGRA8888 true luma detection on iOS frames', () {
      const w = 200, h = 240;
      final bgra = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final idx = (y * w + x) * 4;
          final inPage = x >= 32 && x <= 168 && y >= 30 && y <= 210;
          bgra[idx] = inPage ? 235 : 40; // B
          bgra[idx + 1] = inPage ? 240 : 45; // G
          bgra[idx + 2] = inPage ? 242 : 50; // R
          bgra[idx + 3] = 255; // A
        }
      }
      final corners = CvEngine.detectDocumentCornersFromLuma(
        bgra,
        w,
        h,
        rowStride: w * 4,
        pixelStride: 4,
        isBgra: true,
      );
      expect(corners, isNotNull);
      expect(corners!.length, 4);
      expect(corners[0].dx, closeTo(0.16, 0.06));
      expect(corners[0].dy, closeTo(0.125, 0.06));
    });

    test('does not chop ruled full-frame sheet or get fooled by a thumb on left edge', () {
      const w = 400, h = 500;
      final canvas = img.Image(width: w, height: h);
      img.fill(canvas, color: img.ColorRgb8(242, 240, 244));
      // Small dark desk corner top-left & thin right strip
      img.fillRect(canvas, x1: 0, y1: 0, x2: 18, y2: 20, color: img.ColorRgb8(40, 30, 28));
      img.fillRect(canvas, x1: 390, y1: 0, x2: 399, y2: 499, color: img.ColorRgb8(38, 32, 30));
      // Heavy horizontal ruled lines across the entire sheet (including at y=70%)
      for (var y = 60; y < 480; y += 22) {
        img.drawLine(canvas, x1: 12, y1: y, x2: 388, y2: y, color: img.ColorRgb8(110, 110, 115));
      }
      // Strong divider line at 70% height (mimics Superintendent's Sign line)
      img.fillRect(canvas, x1: 12, y1: 348, x2: 388, y2: 351, color: img.ColorRgb8(40, 40, 42));
      // Orange thumb gripping left margin
      img.fillCircle(canvas, x: 10, y: 265, radius: 26, color: img.ColorRgb8(190, 88, 32));

      final res = CvEngine.detectDocumentCornersDetailed(canvas);
      // Must preserve bottom of the sheet (never cut at the 70% ruled line!)
      expect(res.corners[2].dy, greaterThan(0.95));
      expect(res.corners[3].dy, greaterThan(0.95));
      // Must stay near the real top & right boundaries
      expect(res.corners[0].dy, lessThan(0.05));
      expect(res.corners[1].dx, greaterThan(0.94));
    });

    test('Magic Color flattens uneven purple/gray shadow to pure white while keeping blue ink vivid', () {
      const w = 320, h = 400;
      final canvas = img.Image(width: w, height: h);
      for (var y = 0; y < h; y++) {
        final t = y / (h - 1);
        final bgR = (248 - 72 * t).round();
        final bgG = (248 - 78 * t).round();
        final bgB = (250 - 60 * t).round(); // purplish shadow at bottom
        for (var x = 0; x < w; x++) {
          canvas.setPixelRgb(x, y, bgR, bgG, bgB);
        }
      }
      // Faint back-page bleed-through near middle
      img.fillRect(canvas, x1: 120, y1: 160, x2: 200, y2: 165, color: img.ColorRgb8(205, 200, 210));
      // Dark black printed stroke in shadowed lower half
      img.fillRect(canvas, x1: 40, y1: 310, x2: 220, y2: 318, color: img.ColorRgb8(25, 25, 28));
      // Blue ballpoint stroke
      img.fillRect(canvas, x1: 40, y1: 220, x2: 180, y2: 226, color: img.ColorRgb8(38, 65, 165));

      final enhanced = ImageFilters.applyFilter(canvas, DocumentFilter.magicColor);
      // Top and shadowed bottom paper must both flatten to pure crisp white
      final topPaper = enhanced.getPixel(160, 40);
      final botPaper = enhanced.getPixel(160, 360);
      expect(topPaper.r, greaterThanOrEqualTo(248));
      expect(botPaper.r, greaterThanOrEqualTo(245));
      expect(botPaper.g, greaterThanOrEqualTo(245));
      expect(botPaper.b, greaterThanOrEqualTo(245));
      // Black printed ink stays jet-dark
      final blackInk = enhanced.getPixel(100, 314);
      expect(blackInk.r, lessThan(60));
      // Blue ballpoint stroke stays clearly blue (b >> r)
      final blueInk = enhanced.getPixel(100, 223);
      expect(blueInk.b - blueInk.r, greaterThan(60));
    });

    test('removePaperSpeckles erases floating dust while preserving thin minus/equals bars', () {
      final canvas = img.Image(width: 80, height: 80);
      img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
      // Floating isolated gray dust specks
      canvas.setPixelRgb(15, 15, 185, 185, 185);
      canvas.setPixelRgb(60, 25, 195, 195, 195);
      // Thin 1px horizontal equals sign (=) in mid-gray
      for (var x = 20; x <= 45; x++) {
        canvas.setPixelRgb(x, 50, 140, 140, 140);
        canvas.setPixelRgb(x, 55, 140, 140, 140);
      }

      final cleaned = ImageFilters.removePaperSpeckles(canvas);
      // Isolated dust specks removed
      expect(cleaned.getPixel(15, 15).r, 255);
      expect(cleaned.getPixel(60, 25).r, 255);
      // Thin equals sign 100% preserved
      expect(cleaned.getPixel(32, 50).r, 140);
      expect(cleaned.getPixel(32, 55).r, 140);
    });

    test('cleanMarginsAndDust removes left book-spine gutter without clipping body text', () {
      const w = 300, h = 400;
      final canvas = img.Image(width: w, height: h);
      img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
      // Continuous shaded left book-spine gutter (x = 0..28)
      img.fillRect(canvas, x1: 0, y1: 0, x2: 28, y2: h - 1, color: img.ColorRgb8(165, 170, 185));
      // Clean white margin gap (x = 29..49)
      // Body text block starting at x = 55
      for (var y = 60; y < 340; y += 30) {
        img.fillRect(canvas, x1: 55, y1: y, x2: 250, y2: y + 8, color: img.ColorRgb8(25, 25, 28));
      }

      final cleaned = ImageFilters.cleanMarginsAndDust(canvas);
      // Left gutter whitened cleanly
      expect(cleaned.getPixel(12, 200).r, 255);
      // Body text untouched
      expect(cleaned.getPixel(65, 64).r, lessThan(40));
    });
  });
}
