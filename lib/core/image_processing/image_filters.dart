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

  /// Classic CamScanner-style Shadow Removal using a halo-free tile-percentile
  /// background grid (ignores dark text blocks, ruled lines, stamps, & edges).
  static img.Image _applyShadowRemoval(img.Image src) {
    final bg = _estimatePaperBackground(src);
    final w = src.width;
    final h = src.height;
    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = src.getPixel(x, y);
        final est = bg.sample(x, y);
        final nr = ((px.r / est.$1) * 250.0).round().clamp(0, 255);
        final ng = ((px.g / est.$2) * 250.0).round().clamp(0, 255);
        final nb = ((px.b / est.$3) * 250.0).round().clamp(0, 255);
        out.setPixelRgb(x, y, nr, ng, nb);
      }
    }
    return _applyUnsharpGated(out, amount: 0.24, threshold: 7);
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

  /// Production-grade classic Magic Color (zero AI):
  /// 1. Local tile-percentile illumination flattening (kills shadows & color casts with zero halos)
  /// 2. Soft neutral-white knee (snaps gray paper noise & faint back-page bleed-through to #FFFFFF)
  /// 3. Rich black-point ink punch + vivid chroma preservation (blue pen & red lines stay vibrant)
  /// 4. Noise-gated unsharp mask for razor-sharp letters
  static img.Image _applyMagicColor(img.Image src) {
    final bg = _estimatePaperBackground(src);
    final w = src.width;
    final h = src.height;
    final out = img.Image(width: w, height: h);
    const satBoost = 1.42;

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = src.getPixel(x, y);
        final est = bg.sample(x, y);

        // 1. Per-channel illumination division normalizes paper to neutral white
        var r = ((px.r / est.$1) * 255.0).clamp(0.0, 255.0);
        var g = ((px.g / est.$2) * 255.0).clamp(0.0, 255.0);
        var b = ((px.b / est.$3) * 255.0).clamp(0.0, 255.0);

        // Measure pre-curve chroma so colored ink is never washed out
        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        final chroma = (maxC - minC) / 255.0;
        var lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;

        // 2. Smooth black/white levels stretch: darkens ink & lifts paper cleanly
        //    Slightly gentler on colored ink so blue ballpoint stays luminous
        final whitePt = chroma > 0.09 ? 0.96 : 0.90;
        const blackPt = 0.08;
        double level(double v) {
          final n = ((v / 255.0) - blackPt) / (whitePt - blackPt);
          if (n <= 0.0) return 0.0;
          if (n >= 1.0) return 255.0;
          return math.pow(n, 1.22) * 255.0;
        }

        r = level(r);
        g = level(g);
        b = level(b);

        // 3. Neutral paper & faint bleed-through whitening knee
        lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
        if (lum > 0.82 && chroma < 0.085) {
          // Smoothstep push toward pure white #FFFFFF
          final t = ((lum - 0.82) / 0.14).clamp(0.0, 1.0);
          final push = t * t * (3.0 - 2.0 * t);
          r = r + (255.0 - r) * push;
          g = g + (255.0 - g) * push;
          b = b + (255.0 - b) * push;
        }

        // 4. Boost saturation on colored strokes (pen ink, red margins, stamps)
        final postLum = 0.299 * r + 0.587 * g + 0.114 * b;
        final effSat = chroma < 0.06 ? 1.0 : satBoost;
        r = (postLum + (r - postLum) * effSat).clamp(0.0, 255.0);
        g = (postLum + (g - postLum) * effSat).clamp(0.0, 255.0);
        b = (postLum + (b - postLum) * effSat).clamp(0.0, 255.0);

        out.setPixelRgb(x, y, r.round(), g.round(), b.round());
      }
    }
    return _applyUnsharpGated(out, amount: 0.34, threshold: 8);
  }

  static img.Image _applyGrayscale(img.Image src) {
    final bg = _estimatePaperBackground(src);
    final w = src.width;
    final h = src.height;
    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = src.getPixel(x, y);
        final est = bg.sample(x, y);
        final r = ((px.r / est.$1) * 255.0).clamp(0.0, 255.0);
        final g = ((px.g / est.$2) * 255.0).clamp(0.0, 255.0);
        final b = ((px.b / est.$3) * 255.0).clamp(0.0, 255.0);
        var lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
        lum = ((lum - 0.10) / (0.87 - 0.10)).clamp(0.0, 1.0);
        if (lum > 0.78) {
          final t = ((lum - 0.78) / 0.16).clamp(0.0, 1.0);
          lum = lum + (1.0 - lum) * (t * t * (3.0 - 2.0 * t));
        }
        final v = (lum * 255.0).round().clamp(0, 255);
        out.setPixelRgb(x, y, v, v, v);
      }
    }
    return _applyUnsharpGated(out, amount: 0.25, threshold: 8);
  }

  /// Background-normalized Bradley-Roth adaptive threshold (O(W*H)).
  /// Cleanly removes heavy shadows and faint back-page bleed-through.
  static img.Image _applyAdaptiveThreshold(
    img.Image src, {
    double sensitivity = 0.15,
  }) {
    final bg = _estimatePaperBackground(src);
    final w = src.width;
    final h = src.height;
    final norm = Uint8List(w * h);
    final integral = Int64List(w * h);

    for (var y = 0; y < h; y++) {
      int rowSum = 0;
      for (var x = 0; x < w; x++) {
        final px = src.getPixel(x, y);
        final est = bg.sample(x, y);
        final r = ((px.r / est.$1) * 255.0).clamp(0.0, 255.0);
        final g = ((px.g / est.$2) * 255.0).clamp(0.0, 255.0);
        final b = ((px.b / est.$3) * 255.0).clamp(0.0, 255.0);
        final lum = (0.299 * r + 0.587 * g + 0.114 * b).round().clamp(0, 255);
        norm[y * w + x] = lum;
        rowSum += lum;
        integral[y * w + x] = y == 0 ? rowSum : integral[(y - 1) * w + x] + rowSum;
      }
    }

    final windowRadius = math.max(10, (math.min(w, h) / 18).round());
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

        final lum = norm[y * w + x];
        // Pixels already bright paper (>212 after normalization) never become speckle ink
        final isBlack = lum < 212 && (lum * count < sum * threshFactor);
        final v = isBlack ? 16 : 255;
        out.setPixelRgb(x, y, v, v, v);
      }
    }
    return out;
  }

  /// Eco / High-Contrast mode: pure white paper with crisp dark charcoal ink
  /// tuned for minimal toner/ink usage while preserving thin handwriting.
  static img.Image _applyEcoHighContrast(img.Image src) {
    final bw = _applyAdaptiveThreshold(src, sensitivity: 0.14);
    final out = img.Image(width: bw.width, height: bw.height);
    for (var y = 0; y < bw.height; y++) {
      for (var x = 0; x < bw.width; x++) {
        final px = bw.getPixel(x, y);
        if (px.r > 200) {
          out.setPixelRgb(x, y, 255, 255, 255);
        } else {
          final srcPx = src.getPixel(x, y);
          final lum = (0.299 * srcPx.r + 0.587 * srcPx.g + 0.114 * srcPx.b).round();
          final v = (lum * 0.42).round().clamp(0, 95);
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
    return _applyUnsharpGated(src, amount: amount, threshold: 0);
  }

  /// Noise-gated 3x3 unsharp mask: sharpens crisp letters/edges while leaving
  /// flat white paper regions completely smooth and artifact-free.
  static img.Image _applyUnsharpGated(
    img.Image src, {
    required double amount,
    int threshold = 6,
  }) {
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

        final dr = 4 * c.r - u.r - d.r - l.r - r.r;
        final dg = 4 * c.g - u.g - d.g - l.g - r.g;
        final db = 4 * c.b - u.b - d.b - l.b - r.b;

        if (threshold > 0 && dr.abs() + dg.abs() + db.abs() < threshold * 3) {
          continue;
        }
        final nr = (c.r + strength * dr).round().clamp(0, 255);
        final ng = (c.g + strength * dg).round().clamp(0, 255);
        final nb = (c.b + strength * db).round().clamp(0, 255);
        out.setPixelRgb(x, y, nr, ng, nb);
      }
    }
    return out;
  }

  /// Halo-free local paper background estimator using a tile-based 88th
  /// percentile RGB grid with neighbor smoothing and bilinear upsampling.
  /// Handles uneven shadows, ambient color casts, dark printed boxes,
  /// ruled lines, and faint bleed-through without dark halos.
  static _PaperBackgroundGrid _estimatePaperBackground(img.Image src) {
    final w = src.width;
    final h = src.height;
    final maxSide = math.max(w, h);
    final gx = math.max(6, (w / maxSide * 16).round());
    final gy = math.max(6, (h / maxSide * 16).round());
    final cellW = w / gx;
    final cellH = h / gy;

    final n = gx * gy;
    final rGrid = List<double>.filled(n, 240.0);
    final gGrid = List<double>.filled(n, 240.0);
    final bGrid = List<double>.filled(n, 240.0);
    final lumGrid = List<double>.filled(n, 240.0);

    final allLums = <double>[];
    for (var cy = 0; cy < gy; cy++) {
      final y0 = (cy * cellH).floor().clamp(0, h - 1);
      final y1 = ((cy + 1) * cellH).ceil().clamp(y0 + 1, h);
      final stepY = math.max(1, (y1 - y0) ~/ 18);
      for (var cx = 0; cx < gx; cx++) {
        final x0 = (cx * cellW).floor().clamp(0, w - 1);
        final x1 = ((cx + 1) * cellW).ceil().clamp(x0 + 1, w);
        final stepX = math.max(1, (x1 - x0) ~/ 18);

        final rs = <int>[];
        final gs = <int>[];
        final bs = <int>[];
        for (var y = y0; y < y1; y += stepY) {
          for (var x = x0; x < x1; x += stepX) {
            final px = src.getPixel(x, y);
            rs.add(px.r.toInt());
            gs.add(px.g.toInt());
            bs.add(px.b.toInt());
          }
        }
        rs.sort();
        gs.sort();
        bs.sort();
        final pIdx = (rs.length * 0.88).floor().clamp(0, rs.length - 1);
        final rv = rs[pIdx].toDouble();
        final gv = gs[pIdx].toDouble();
        final bv = bs[pIdx].toDouble();
        final idx = cy * gx + cx;
        rGrid[idx] = rv;
        gGrid[idx] = gv;
        bGrid[idx] = bv;
        final lum = 0.299 * rv + 0.587 * gv + 0.114 * bv;
        lumGrid[idx] = lum;
        allLums.add(lum);
      }
    }

    // Clamp outlier dark cells (e.g. thick black header banner or thumb on edge)
    // to nearby bright paper tiles so backgrounds never turn gray or produce halos.
    allLums.sort();
    final refLum = allLums[(allLums.length * 0.65).floor().clamp(0, allLums.length - 1)];
    final validMin = refLum * 0.62;
    for (var pass = 0; pass < 3; pass++) {
      final nr = List<double>.from(rGrid);
      final ng = List<double>.from(gGrid);
      final nb = List<double>.from(bGrid);
      final nl = List<double>.from(lumGrid);
      for (var cy = 0; cy < gy; cy++) {
        for (var cx = 0; cx < gx; cx++) {
          final idx = cy * gx + cx;
          if (lumGrid[idx] >= validMin) continue;
          double sr = 0, sg = 0, sb = 0, sw = 0;
          for (var dy = -1; dy <= 1; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
              final nx = cx + dx;
              final ny = cy + dy;
              if (nx < 0 || nx >= gx || ny < 0 || ny >= gy) continue;
              final nIdx = ny * gx + nx;
              if (lumGrid[nIdx] >= validMin) {
                sr += rGrid[nIdx];
                sg += gGrid[nIdx];
                sb += bGrid[nIdx];
                sw += 1.0;
              }
            }
          }
          if (sw > 0) {
            nr[idx] = sr / sw;
            ng[idx] = sg / sw;
            nb[idx] = sb / sw;
            nl[idx] = 0.299 * nr[idx] + 0.587 * ng[idx] + 0.114 * nb[idx];
          }
        }
      }
      for (var i = 0; i < n; i++) {
        rGrid[i] = nr[i];
        gGrid[i] = ng[i];
        bGrid[i] = nb[i];
        lumGrid[i] = nl[i];
      }
    }

    // Smooth the grid gently (2 passes of 3x3 weighted blur) so gradients are silky
    for (var pass = 0; pass < 2; pass++) {
      final sr = List<double>.from(rGrid);
      final sg = List<double>.from(gGrid);
      final sb = List<double>.from(bGrid);
      for (var cy = 0; cy < gy; cy++) {
        for (var cx = 0; cx < gx; cx++) {
          double rr = 0, gg = 0, bb = 0, wt = 0;
          for (var dy = -1; dy <= 1; dy++) {
            final ny = (cy + dy).clamp(0, gy - 1);
            for (var dx = -1; dx <= 1; dx++) {
              final nx = (cx + dx).clamp(0, gx - 1);
              final wgt = (dx == 0 && dy == 0)
                  ? 4.0
                  : (dx == 0 || dy == 0)
                      ? 2.0
                      : 1.0;
              final nIdx = ny * gx + nx;
              rr += rGrid[nIdx] * wgt;
              gg += gGrid[nIdx] * wgt;
              bb += bGrid[nIdx] * wgt;
              wt += wgt;
            }
          }
          final idx = cy * gx + cx;
          sr[idx] = math.max(36.0, rr / wt);
          sg[idx] = math.max(36.0, gg / wt);
          sb[idx] = math.max(36.0, bb / wt);
        }
      }
      for (var i = 0; i < n; i++) {
        rGrid[i] = sr[i];
        gGrid[i] = sg[i];
        bGrid[i] = sb[i];
      }
    }

    return _PaperBackgroundGrid(w, h, gx, gy, rGrid, gGrid, bGrid);
  }
}

class _PaperBackgroundGrid {
  const _PaperBackgroundGrid(
    this.width,
    this.height,
    this.gx,
    this.gy,
    this.r,
    this.g,
    this.b,
  );

  final int width;
  final int height;
  final int gx;
  final int gy;
  final List<double> r;
  final List<double> g;
  final List<double> b;

  (double, double, double) sample(int x, int y) {
    final fx = ((x + 0.5) / width) * gx - 0.5;
    final fy = ((y + 0.5) / height) * gy - 0.5;
    final x0 = fx.floor().clamp(0, gx - 1);
    final y0 = fy.floor().clamp(0, gy - 1);
    final x1 = (x0 + 1).clamp(0, gx - 1);
    final y1 = (y0 + 1).clamp(0, gy - 1);
    final tx = (fx - x0).clamp(0.0, 1.0);
    final ty = (fy - y0).clamp(0.0, 1.0);

    final i00 = y0 * gx + x0;
    final i10 = y0 * gx + x1;
    final i01 = y1 * gx + x0;
    final i11 = y1 * gx + x1;

    final w00 = (1.0 - tx) * (1.0 - ty);
    final w10 = tx * (1.0 - ty);
    final w01 = (1.0 - tx) * ty;
    final w11 = tx * ty;

    return (
      math.max(36.0, r[i00] * w00 + r[i10] * w10 + r[i01] * w01 + r[i11] * w11),
      math.max(36.0, g[i00] * w00 + g[i10] * w10 + g[i01] * w01 + g[i11] * w11),
      math.max(36.0, b[i00] * w00 + b[i10] * w10 + b[i01] * w01 + b[i11] * w11),
    );
  }
}
