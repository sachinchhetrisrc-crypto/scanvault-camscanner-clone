import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class StitchService {
  StitchService._();

  /// Places Front and Back ID card images cleanly centered on a white A4 page
  /// (1240 x 1754 px, ~150 DPI) with thin subtle guide frames.
  static Future<Uint8List> stitchIdCardToA4(
    Uint8List frontBytes,
    Uint8List backBytes,
  ) {
    return Isolate.run(() {
      const pageW = 1240;
      const pageH = 1754;
      final canvas = img.Image(width: pageW, height: pageH);
      img.fill(canvas, color: img.ColorRgb8(255, 255, 255));

      final frontRaw = img.decodeImage(frontBytes);
      final backRaw = img.decodeImage(backBytes);
      if (frontRaw == null || backRaw == null) {
        return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
      }

      final front = img.bakeOrientation(frontRaw);
      final back = img.bakeOrientation(backRaw);

      // Standard ID-1 proportions scaled generously for crisp A4 printing
      const targetCardW = 860;
      const maxCardH = 560;

      final fFit = _fitInside(front, targetCardW, maxCardH);
      final bFit = _fitInside(back, targetCardW, maxCardH);

      final gap = 120;
      final totalH = fFit.height + gap + bFit.height;
      final startY = ((pageH - totalH) / 2).round().clamp(80, pageH);

      final fx = ((pageW - fFit.width) / 2).round();
      final bx = ((pageW - bFit.width) / 2).round();
      final by = startY + fFit.height + gap;

      img.drawRect(
        canvas,
        x1: fx - 2,
        y1: startY - 2,
        x2: fx + fFit.width + 2,
        y2: startY + fFit.height + 2,
        color: img.ColorRgb8(210, 215, 220),
        thickness: 2,
      );
      img.compositeImage(canvas, fFit, dstX: fx, dstY: startY);

      img.drawRect(
        canvas,
        x1: bx - 2,
        y1: by - 2,
        x2: bx + bFit.width + 2,
        y2: by + bFit.height + 2,
        color: img.ColorRgb8(210, 215, 220),
        thickness: 2,
      );
      img.compositeImage(canvas, bFit, dstX: bx, dstY: by);

      return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
    });
  }

  /// Splits a 2-page book spread horizontally along [splitRatio] (0.25..0.75)
  /// into Left and Right sequential page JPEGs.
  static Future<({Uint8List left, Uint8List right})> splitBookSpread(
    Uint8List spreadBytes, {
    double splitRatio = 0.5,
  }) {
    return Isolate.run(() {
      final raw = img.decodeImage(spreadBytes);
      if (raw == null) return (left: spreadBytes, right: spreadBytes);
      final oriented = img.bakeOrientation(raw);
      final ratio = splitRatio.clamp(0.25, 0.75);
      final splitX = (oriented.width * ratio).round();

      final left = img.copyCrop(
        oriented,
        x: 0,
        y: 0,
        width: splitX,
        height: oriented.height,
      );
      final right = img.copyCrop(
        oriented,
        x: splitX,
        y: 0,
        width: oriented.width - splitX,
        height: oriented.height,
      );

      return (
        left: Uint8List.fromList(img.encodeJpg(left, quality: 92)),
        right: Uint8List.fromList(img.encodeJpg(right, quality: 92)),
      );
    });
  }

  /// Stitches multiple document pages vertically into one continuous Long Image.
  static Future<Uint8List> stitchLongImage(
    List<Uint8List> pagesBytes, {
    int targetWidth = 1080,
    int dividerPx = 12,
  }) {
    return Isolate.run(() {
      final resized = <img.Image>[];
      int totalH = 0;

      for (final b in pagesBytes) {
        final decoded = img.decodeImage(b);
        if (decoded == null) continue;
        final oriented = img.bakeOrientation(decoded);
        final scale = targetWidth / oriented.width;
        final h = math.max(1, (oriented.height * scale).round());
        resized.add(
          img.copyResize(
            oriented,
            width: targetWidth,
            height: h,
            interpolation: img.Interpolation.linear,
          ),
        );
        totalH += h;
      }

      if (resized.isEmpty) {
        return Uint8List(0);
      }

      totalH += dividerPx * (resized.length - 1);
      final canvas = img.Image(width: targetWidth, height: totalH);
      img.fill(canvas, color: img.ColorRgb8(232, 236, 239));

      int y = 0;
      for (var i = 0; i < resized.length; i++) {
        img.compositeImage(canvas, resized[i], dstX: 0, dstY: y);
        y += resized[i].height + dividerPx;
      }

      return Uint8List.fromList(img.encodeJpg(canvas, quality: 88));
    });
  }

  static img.Image _fitInside(img.Image src, int maxW, int maxH) {
    final scale = math.min(maxW / src.width, maxH / src.height);
    final w = math.max(1, (src.width * scale).round());
    final h = math.max(1, (src.height * scale).round());
    return img.copyResize(
      src,
      width: w,
      height: h,
      interpolation: img.Interpolation.linear,
    );
  }
}
