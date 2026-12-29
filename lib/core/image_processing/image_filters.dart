import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:image/image.dart' as img;

import '../models/scan_page.dart';
import 'cv_engine.dart';

class ImageProcessRequest {
  const ImageProcessRequest({
    required this.sourceBytes,
    required this.filter,
    this.brightness = 0.0,
    this.contrast = 0.0,
    this.sharpness = 0.0,
    this.rotationQuarter = 0,
    this.deskewDegrees = 0.0,
    this.cropCorners,
    this.maxDimension = 2000,
    this.jpegQuality = 88,
  });

  final Uint8List sourceBytes;
  final DocumentFilter filter;
  final double brightness;
  final double contrast;
  final double sharpness;
  final int rotationQuarter;
  final double deskewDegrees;
  final List<Offset>? cropCorners;
  final int maxDimension;
  final int jpegQuality;
}

class ImageProcessResult {
  const ImageProcessResult({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final int width;
  final int height;
}

class ImageFilters {
  ImageFilters._();

  /// Runs the full classic CV crop + rotate + deskew + filter + manual
  /// adjustment pipeline off the UI thread.
  static Future<ImageProcessResult> processInIsolate(
    ImageProcessRequest request,
  ) {
    return Isolate.run(() => processSync(request));
  }

  /// Auto-detects 4 document corners off the UI thread with found/confidence metadata.
  static Future<DocumentDetectionResult> detectCornersDetailedInIsolate(
    Uint8List bytes,
  ) {
    return Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        return const DocumentDetectionResult(
          corners: CvEngine.defaultCorners,
          found: false,
          confidence: 0.0,
        );
      }
      final oriented = img.bakeOrientation(decoded);
      return CvEngine.detectDocumentCornersDetailed(oriented);
    });
  }

  /// Auto-detects 4 document corners off the UI thread.
  static Future<List<Offset>> detectCornersInIsolate(Uint8List bytes) async {
    final res = await detectCornersDetailedInIsolate(bytes);
    return res.corners;
  }

  /// Estimates text-line skew angle (degrees in -12..+12) off the UI thread.
  static Future<double> estimateSkewAngleInIsolate(Uint8List bytes) {
    return Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return 0.0;
      final oriented = img.bakeOrientation(decoded);
      return CvEngine.estimateSkewAngle(oriented);
    });
  }

  static ImageProcessResult processSync(ImageProcessRequest req) {
    final decoded = img.decodeImage(req.sourceBytes);
    if (decoded == null) {
      return ImageProcessResult(bytes: req.sourceBytes, width: 0, height: 0);
    }

    var working = img.bakeOrientation(decoded);

    // 1. Perspective warp crop
    if (req.cropCorners != null && req.cropCorners!.length == 4) {
      working = CvEngine.perspectiveWarp(working, req.cropCorners!);
    }

    // 2. Cap resolution for crisp speed & reasonable storage footprint
    final maxDim = math.max(working.width, working.height);
    if (maxDim > req.maxDimension) {
      final scale = req.maxDimension / maxDim;
      working = img.copyResize(
        working,
        width: (working.width * scale).round(),
        height: (working.height * scale).round(),
        interpolation: img.Interpolation.linear,
      );
    }

    // 3. Quarter-turn rotations
    final q = req.rotationQuarter % 4;
    if (q != 0) {
      working = img.copyRotate(working, angle: q * 90);
    }

    // 4. Fine deskew rotation
    if (req.deskewDegrees.abs() > 0.15) {
      working = img.copyRotate(
        working,
        angle: req.deskewDegrees,
        interpolation: img.Interpolation.linear,
      );
    }

    // 5. Classic document filter
    working = applyFilter(working, req.filter);

    // 6. Manual brightness / contrast / sharpness adjustments
    if (req.brightness.abs() > 0.01 || req.contrast.abs() > 0.01) {
      working = applyBrightnessContrast(working, req.brightness, req.contrast);
    }
    if (req.sharpness > 0.02) {
      working = applySharpness(working, req.sharpness);
    }

    final encoded = Uint8List.fromList(
      img.encodeJpg(working, quality: req.jpegQuality),
    );
    return ImageProcessResult(
      bytes: encoded,
      width: working.width,
      height: working.height,
    );
  }

  static img.Image applyFilter(img.Image src, DocumentFilter filter) {
    switch (filter) {
      case DocumentFilter.original:
        return src;
      case DocumentFilter.lighten:
        return _applyLighten(src);
      case DocumentFilter.magicColor:
        return _applyMagicColor(src);
      case DocumentFilter.shadowRemoval:
        return _applyShadowRemoval(src);
      case DocumentFilter.grayscale:
        return _applyGrayscale(src);
      case DocumentFilter.blackAndWhite:
        return _applyAdaptiveThreshold(src, sensitivity: 0.13);
      case DocumentFilter.ecoHighContrast:
        return _applyEcoHighContrast(src);
    }
  }

  /// Classic illumination-division shadow removal (O(W*H) integral-image box
  /// blur background estimation): divides each channel by its local paper
  /// background estimate so harsh phone shadows vanish cleanly.
  static img.Image _applyShadowRemoval(img.Image src) {
    final w = src.width;
    final h = src.height;
    final rInt = Int64List(w * h);
    final gInt = Int64List(w * h);
    final bInt = Int64List(w * h);

    for (var y = 0; y < h; y++) {
      int rr = 0, gg = 0, bb = 0;
      final row = y * w;
      for (var x = 0; x < w; x++) {
        final px = src.getPixel(x, y);
        rr += px.r.toInt();
        gg += px.g.toInt();
        bb += px.b.toInt();
        final idx = row + x;
        rInt[idx] = y == 0 ? rr : rInt[idx - w] + rr;
        gInt[idx] = y == 0 ? gg : gInt[idx - w] + gg;
        bInt[idx] = y == 0 ? bb : bInt[idx - w] + bb;
      }
    }

    final rad = math.max(12, (math.min(w, h) / 14).round());
    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      final y1 = math.max(0, y - rad);
      final y2 = math.min(h - 1, y + rad);
      for (var x = 0; x < w; x++) {
        final x1 = math.max(0, x - rad);
        final x2 = math.min(w - 1, x + rad);
        final count = (x2 - x1 + 1) * (y2 - y1 + 1);

        int boxSum(Int64List integral) {
          var s = integral[y2 * w + x2];
          if (y1 > 0) s -= integral[(y1 - 1) * w + x2];
          if (x1 > 0) s -= integral[y2 * w + (x1 - 1)];
          if (x1 > 0 && y1 > 0) s += integral[(y1 - 1) * w + (x1 - 1)];
          return s;
        }

        final bgR = math.max(24.0, boxSum(rInt) / count);
        final bgG = math.max(24.0, boxSum(gInt) / count);
        final bgB = math.max(24.0, boxSum(bInt) / count);
        final px = src.getPixel(x, y);

        final nr = ((px.r / bgR) * 246.0).round().clamp(0, 255);
        final ng = ((px.g / bgG) * 246.0).round().clamp(0, 255);
        final nb = ((px.b / bgB) * 246.0).round().clamp(0, 255);
        out.setPixelRgb(x, y, nr, ng, nb);
      }
    }
    return applySharpness(out, 0.2);
  }

  static img.Image _applyLighten(img.Image src) {
    final out = img.Image.from(src);
    for (final px in out) {
      final r = (math.pow(px.r / 255.0, 0.72) * 255.0).round().clamp(0, 255);
      final g = (math.pow(px.g / 255.0, 0.72) * 255.0).round().clamp(0, 255);
      final b = (math.pow(px.b / 255.0, 0.72) * 255.0).round().clamp(0, 255);
      px
        ..r = r
        ..g = g
        ..b = b;
    }
    return out;
  }

  /// Classic CamScanner-style Magic Color: percentile white-balance stretch
  /// so paper backgrounds snap to crisp white while ink/colors stay vibrant.
  static img.Image _applyMagicColor(img.Image src) {
    final hist = List<int>.filled(256, 0);
    final step = math.max(1, (src.width * src.height) ~/ 15000);
    int sampled = 0;
    for (var y = 0; y < src.height; y += step) {
      for (var x = 0; x < src.width; x++) {
        final px = src.getPixel(x, y);
        final lum = (0.299 * px.r + 0.587 * px.g + 0.114 * px.b).round().clamp(0, 255);
        hist[lum]++;
        sampled++;
      }
    }

    int lowCut = 0, highCut = 255, acc = 0;
    final lowTarget = (sampled * 0.02).round();
    final highTarget = (sampled * 0.90).round();
    for (var i = 0; i < 256; i++) {
      acc += hist[i];
      if (acc >= lowTarget && lowCut == 0) lowCut = i;
      if (acc >= highTarget) {
        highCut = i;
        break;
      }
    }
    if (highCut <= lowCut + 20) {
      lowCut = 10;
      highCut = 230;
    }
    final range = (highCut - lowCut).toDouble();

    final out = img.Image.from(src);
    const satBoost = 1.28;
    for (final px in out) {
      // Stretch levels to brighten paper background
      var r = ((px.r - lowCut) / range * 255.0).clamp(0.0, 255.0);
      var g = ((px.g - lowCut) / range * 255.0).clamp(0.0, 255.0);
      var b = ((px.b - lowCut) / range * 255.0).clamp(0.0, 255.0);

      // Gentle contrast S-curve around midtone
      r = _contrastCurve(r, 1.18);
      g = _contrastCurve(g, 1.18);
      b = _contrastCurve(b, 1.18);

      // Saturation boost so colored stamps/highlights pop
      final lum = 0.299 * r + 0.587 * g + 0.114 * b;
      r = (lum + (r - lum) * satBoost).clamp(0.0, 255.0);
      g = (lum + (g - lum) * satBoost).clamp(0.0, 255.0);
      b = (lum + (b - lum) * satBoost).clamp(0.0, 255.0);

      px
        ..r = r.round()
        ..g = g.round()
        ..b = b.round();
    }
    return applySharpness(out, 0.28);
  }

  static img.Image _applyGrayscale(img.Image src) {
    final out = img.Image(width: src.width, height: src.height);
    for (var y = 0; y < src.height; y++) {
      for (var x = 0; x < src.width; x++) {
        final px = src.getPixel(x, y);
        final lum = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
        final boosted = _contrastCurve(lum, 1.2).round().clamp(0, 255);
        out.setPixelRgb(x, y, boosted, boosted, boosted);
      }
    }
    return out;
  }

  /// Bradley-Roth integral-image adaptive threshold in O(W * H) time.
  /// Handles uneven shadows & camera flash falloff cleanly without AI.
  static img.Image _applyAdaptiveThreshold(
    img.Image src, {
    double sensitivity = 0.13,
  }) {
    final w = src.width;
    final h = src.height;
    final integral = Int64List(w * h);

    for (var y = 0; y < h; y++) {
      int rowSum = 0;
      for (var x = 0; x < w; x++) {
        final px = src.getPixel(x, y);
        final lum = (0.299 * px.r + 0.587 * px.g + 0.114 * px.b).round();
        rowSum += lum;
        integral[y * w + x] = y == 0 ? rowSum : integral[(y - 1) * w + x] + rowSum;
      }
    }

    final windowRadius = math.max(8, (math.min(w, h) / 16).round());
    final out = img.Image(width: w, height: h);
    final threshFactor = 1.0 - sensitivity;

    for (var y = 0; y < h; y++) {
      final y1 = math.max(0, y - windowRadius);
      final y2 = math.min(h - 1, y + windowRadius);
      for (var x = 0; x < w; x++) {
        final x1 = math.max(0, x - windowRadius);
        final x2 = math.min(w - 1, x + windowRadius);
        final count = (x2 - x1 + 1) * (y2 - y1 + 1);

        var sum = integral[y2 * w + x2];
        if (y1 > 0) sum -= integral[(y1 - 1) * w + x2];
        if (x1 > 0) sum -= integral[y2 * w + (x1 - 1)];
        if (x1 > 0 && y1 > 0) sum += integral[(y1 - 1) * w + (x1 - 1)];

        final px = src.getPixel(x, y);
        final lum = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
        final isBlack = lum * count < sum * threshFactor;
        final v = isBlack ? 18 : 255;
        out.setPixelRgb(x, y, v, v, v);
      }
    }
    return out;
  }

  /// Eco / High-Contrast mode: whitens background aggressively to save toner/ink
  /// while keeping thin strokes dark and crisp.
  static img.Image _applyEcoHighContrast(img.Image src) {
    final bw = _applyAdaptiveThreshold(src, sensitivity: 0.10);
    // Lightly darken crisp edges while ensuring pure white background
    final out = img.Image(width: bw.width, height: bw.height);
    for (var y = 0; y < bw.height; y++) {
      for (var x = 0; x < bw.width; x++) {
        final px = bw.getPixel(x, y);
        final srcPx = src.getPixel(x, y);
        if (px.r > 200) {
          out.setPixelRgb(x, y, 255, 255, 255);
        } else {
          // Dark crisp charcoal ink
          final lum = (0.299 * srcPx.r + 0.587 * srcPx.g + 0.114 * srcPx.b).round();
          final v = (lum * 0.45).round().clamp(0, 110);
          out.setPixelRgb(x, y, v, v, v);
        }
      }
    }
    return out;
  }

  static img.Image applyBrightnessContrast(
    img.Image src,
    double brightness,
    double contrast,
  ) {
    final out = img.Image.from(src);
    final brightOffset = brightness * 90.0;
    final cFactor = math.pow(1.0 + contrast, 2.0).toDouble();
    for (final px in out) {
      final r = (((px.r - 128.0) * cFactor) + 128.0 + brightOffset).round().clamp(0, 255);
      final g = (((px.g - 128.0) * cFactor) + 128.0 + brightOffset).round().clamp(0, 255);
      final b = (((px.b - 128.0) * cFactor) + 128.0 + brightOffset).round().clamp(0, 255);
      px
        ..r = r
        ..g = g
        ..b = b;
    }
    return out;
  }

  /// 3x3 unsharp kernel blend controlled by [amount] in 0.0..1.0.
  static img.Image applySharpness(img.Image src, double amount) {
    final strength = amount.clamp(0.0, 1.0) * 0.85;
    if (strength <= 0.01) return src;
    final w = src.width;
    final h = src.height;
    final out = img.Image.from(src);

    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final c = src.getPixel(x, y);
        final u = src.getPixel(x, y - 1);
        final d = src.getPixel(x, y + 1);
        final l = src.getPixel(x - 1, y);
        final r = src.getPixel(x + 1, y);

        final nr = (c.r + strength * (4 * c.r - u.r - d.r - l.r - r.r)).round().clamp(0, 255);
        final ng = (c.g + strength * (4 * c.g - u.g - d.g - l.g - r.g)).round().clamp(0, 255);
        final nb = (c.b + strength * (4 * c.b - u.b - d.b - l.b - r.b)).round().clamp(0, 255);
        out.setPixelRgb(x, y, nr, ng, nb);
      }
    }
    return out;
  }

  static double _contrastCurve(double v, double factor) {
    return ((v - 128.0) * factor + 128.0).clamp(0.0, 255.0);
  }
}
