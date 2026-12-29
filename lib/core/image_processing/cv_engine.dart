import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:image/image.dart' as img;

class DocumentDetectionResult {
  const DocumentDetectionResult({
    required this.corners,
    required this.found,
    required this.confidence,
  });

  /// Normalized clockwise corners: [topLeft, topRight, bottomRight, bottomLeft].
  final List<Offset> corners;

  /// True when a real document boundary was detected (false = fallback inset box).
  final bool found;

  /// Normalized quality score (0.0..1.0+) for the winning quad candidate.
  final double confidence;
}

/// Pure-Dart classic computer vision engine tuned for real-world document scanning:
/// - Grayscale morphological closing (text erasure) so printed words never break
///   or dominate edge thresholds
/// - 4-strategy candidate generation:
///     1. Text-erased Canny edges + dilation
///     2. RGB border-color distance segmentation (separates same-brightness paper/wood)
///     3. Otsu bright-paper segmentation
///     4. Shadow-resistant illumination-normalized Otsu segmentation
/// - Greedy minimum-area-loss convex hull reduction to EXACTLY 4 corners
///   (works cleanly at any rotation angle and perspective tilt)
/// - Normal-aligned gradient support scoring along all 4 quad edges
/// - Centroid-angle clockwise corner ordering (bowtie-proof)
/// - Exact 3x3 projective homography solver & bilinear inverse perspective warp
class CvEngine {
  CvEngine._();

  static const List<Offset> defaultCorners = [
    Offset(0.06, 0.06),
    Offset(0.94, 0.06),
    Offset(0.94, 0.94),
    Offset(0.06, 0.94),
  ];

  static const List<Offset> fullCorners = [
    Offset(0.0, 0.0),
    Offset(1.0, 0.0),
    Offset(1.0, 1.0),
    Offset(0.0, 1.0),
  ];

  /// Detects document boundaries returning both the 4 corners and whether a
  /// real document quad was confidently found.
  static DocumentDetectionResult detectDocumentCornersDetailed(img.Image source) {
    const maxDim = 240;
    final scale = math.min(1.0, maxDim / math.max(source.width, source.height));
    final w = math.max(16, (source.width * scale).round());
    final h = math.max(16, (source.height * scale).round());
    final small = scale < 1.0
        ? img.copyResize(
            source,
            width: w,
            height: h,
            interpolation: img.Interpolation.average,
          )
        : source;

    final n = w * h;
    final gray = List<double>.filled(n, 0);
    final rArr = List<double>.filled(n, 0);
    final gArr = List<double>.filled(n, 0);
    final bArr = List<double>.filled(n, 0);

    for (var y = 0; y < h; y++) {
      final row = y * w;
      for (var x = 0; x < w; x++) {
        final px = small.getPixel(x, y);
        final r = px.r.toDouble();
        final g = px.g.toDouble();
        final b = px.b.toDouble();
        rArr[row + x] = r;
        gArr[row + x] = g;
        bArr[row + x] = b;
        gray[row + x] = 0.299 * r + 0.587 * g + 0.114 * b;
      }
    }

    final best = _detectMultiStrategy(
      gray,
      w,
      h,
      rArr: rArr,
      gArr: gArr,
      bArr: bArr,
    );
    if (best == null) {
      return const DocumentDetectionResult(
        corners: fullCorners,
        found: false,
        confidence: 0.0,
      );
    }
    return DocumentDetectionResult(
      corners: best.quad,
      found: true,
      confidence: best.score,
    );
  }

  /// Detects the most likely 4-corner document boundary, returning normalized
  /// clockwise corners: [topLeft, topRight, bottomRight, bottomLeft].
  static List<Offset> detectDocumentCorners(img.Image source) {
    return detectDocumentCornersDetailed(source).corners;
  }

  /// Fast live-preview document detection directly from a camera YUV Y-plane
  /// (Android) or BGRA8888 plane (iOS). Returns null when no strong document
  /// quad is present.
  static List<Offset>? detectDocumentCornersFromLuma(
    Uint8List buffer,
    int width,
    int height, {
    int rowStride = 0,
    int pixelStride = 1,
    int maxDim = 180,
    int rotateQuarterTurns = 0,
    bool isBgra = false,
    bool mirrorHorizontal = false,
  }) {
    if (width < 16 || height < 16 || buffer.isEmpty) return null;
    final stride = rowStride <= 0 ? width * pixelStride : rowStride;
    final scale = math.min(1.0, maxDim / math.max(width, height));
    final sw = math.max(16, (width * scale).round());
    final sh = math.max(16, (height * scale).round());

    final n = sw * sh;
    final gray = List<double>.filled(n, 0);
    List<double>? rArr;
    List<double>? gArr;
    List<double>? bArr;
    if (isBgra && pixelStride >= 3) {
      rArr = List<double>.filled(n, 0);
      gArr = List<double>.filled(n, 0);
      bArr = List<double>.filled(n, 0);
    }

    for (var y = 0; y < sh; y++) {
      final sy = ((y / sh) * height).floor().clamp(0, height - 1);
      final rowOff = sy * stride;
      final outRow = y * sw;
      for (var x = 0; x < sw; x++) {
        final sx = ((x / sw) * width).floor().clamp(0, width - 1);
        final idx = rowOff + sx * pixelStride;
        if (isBgra && idx + 2 < buffer.length && rArr != null) {
          final b = buffer[idx].toDouble();
          final g = buffer[idx + 1].toDouble();
          final r = buffer[idx + 2].toDouble();
          rArr[outRow + x] = r;
          gArr![outRow + x] = g;
          bArr![outRow + x] = b;
          gray[outRow + x] = 0.299 * r + 0.587 * g + 0.114 * b;
        } else {
          gray[outRow + x] = idx < buffer.length ? buffer[idx].toDouble() : 0.0;
        }
      }
    }

    final best = _detectMultiStrategy(
      gray,
      sw,
      sh,
      rArr: rArr,
      gArr: gArr,
      bArr: bArr,
    );
    if (best == null) return null;

    var corners = best.quad;
    final q = ((rotateQuarterTurns % 4) + 4) % 4;
    if (q != 0) {
      corners = corners.map((c) {
        return switch (q) {
          1 => Offset(1.0 - c.dy, c.dx),
          2 => Offset(1.0 - c.dx, 1.0 - c.dy),
          3 => Offset(c.dy, 1.0 - c.dx),
          _ => c,
        };
      }).toList();
    }
    if (mirrorHorizontal) {
      corners = corners.map((c) => Offset(1.0 - c.dx, c.dy)).toList();
    }
    return orderCorners(corners);
  }

  /// Returns true when every corner in [a] is within [threshold] (normalized
  /// distance) of the matching corner in [b]. Used for stability auto-shutter.
  static bool cornersAreClose(
    List<Offset> a,
    List<Offset> b, {
    double threshold = 0.04,
  }) {
    if (a.length != 4 || b.length != 4) return false;
    for (var i = 0; i < 4; i++) {
      if ((a[i] - b[i]).distance > threshold) return false;
    }
    return true;
  }

  /// Exponential moving average smoothing between previous and newly detected
  /// corners so live camera edge overlays glide smoothly instead of jittering.
  static List<Offset> smoothCorners(
    List<Offset> previous,
    List<Offset> next, {
    double alpha = 0.42,
  }) {
    if (previous.length != 4 || next.length != 4) return next;
    final a = alpha.clamp(0.1, 1.0);
    return List<Offset>.generate(4, (i) {
      return Offset(
        previous[i].dx * (1 - a) + next[i].dx * a,
        previous[i].dy * (1 - a) + next[i].dy * a,
      );
    });
  }

  /// Classic horizontal projection-profile skew estimator (zero AI).
  static double estimateSkewAngle(img.Image source) {
    const maxDim = 220;
    final scale = math.min(1.0, maxDim / math.max(source.width, source.height));
    final w = math.max(24, (source.width * scale).round());
    final h = math.max(24, (source.height * scale).round());
    final small = scale < 1.0
        ? img.copyResize(
            source,
            width: w,
            height: h,
            interpolation: img.Interpolation.average,
          )
        : source;

    final lums = List<double>.filled(w * h, 0);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = small.getPixel(x, y);
        lums[y * w + x] = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
      }
    }
    // Flatten shadows before separating ink pixels so half-page shadows are never treated as ink
    final norm = _normalizeIllumination(lums, w, h);
    const threshold = 158.0;
    final cx = w * 0.5;
    final cy = h * 0.5;
    final inkX = <double>[];
    final inkY = <double>[];
    for (var y = (h * 0.08).round(); y < (h * 0.92).round(); y++) {
      for (var x = (w * 0.08).round(); x < (w * 0.92).round(); x++) {
        if (norm[y * w + x] < threshold) {
          inkX.add(x - cx);
          inkY.add(y - cy);
        }
      }
    }
    if (inkX.length < 40) return 0.0;

    double bestAngle = 0.0;
    double bestScore = -1.0;
    final bins = h + 40;

    double scoreAngle(double deg) {
      final rad = deg * math.pi / 180.0;
      final s = math.sin(rad);
      final c = math.cos(rad);
      final hist = List<int>.filled(bins, 0);
      final mid = bins * 0.5;
      for (var i = 0; i < inkX.length; i++) {
        final ry = (inkX[i] * s + inkY[i] * c + mid).round();
        if (ry >= 0 && ry < bins) hist[ry]++;
      }
      double sumSq = 0;
      for (var i = 1; i < bins; i++) {
        final d = (hist[i] - hist[i - 1]).toDouble();
        sumSq += d * d;
      }
      return sumSq;
    }

    for (var deg = -12.0; deg <= 12.0; deg += 1.0) {
      final sc = scoreAngle(deg);
      if (sc > bestScore) {
        bestScore = sc;
        bestAngle = deg;
      }
    }
    final coarseBest = bestAngle;
    for (var d = -1.0; d <= 1.0; d += 0.25) {
      final deg = (coarseBest + d).clamp(-12.0, 12.0);
      final sc = scoreAngle(deg);
      if (sc > bestScore) {
        bestScore = sc;
        bestAngle = deg;
      }
    }
    return bestAngle;
  }

  /// Generates an edge-map preview image (for optional debug/scanner visualization).
  static img.Image computeEdgeMapPreview(img.Image source) {
    final w = source.width;
    final h = source.height;
    final gray = List<double>.filled(w * h, 0);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = source.getPixel(x, y);
        gray[y * w + x] = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
      }
    }
    final closed = _morphCloseGray(gray, w, h, radius: 3);
    final blurred = _gaussianBlur5x5(closed, w, h);
    final edges = _cannyEdgeDetect(blurred, w, h);
    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = edges[y * w + x] ? 255 : 0;
        out.setPixelRgb(x, y, v, v, v);
      }
    }
    return out;
  }

  static ({List<Offset> quad, double score})? _detectMultiStrategy(
    List<double> gray,
    int w,
    int h, {
    List<double>? rArr,
    List<double>? gArr,
    List<double>? bArr,
  }) {
    // 1. Morphological closing erases dark text lines & logos inside white paper
    //    so only the outer page silhouette drives edge/threshold detectors!
    final closedGray = _morphCloseGray(gray, w, h, radius: 4);
    final smooth = _gaussianBlur5x5(closedGray, w, h);

    // Precompute Sobel gradient field on text-erased image for edge-support scoring
    final grad = _sobelGradients(smooth, w, h);
    // Also compute smoothed RGB planes & gradient magnitude once if available
    List<double>? sr;
    List<double>? sg;
    List<double>? sb;
    List<double>? colorGrad;
    if (rArr != null && gArr != null && bArr != null) {
      sr = _gaussianBlur5x5(_morphCloseGray(rArr, w, h, radius: 3), w, h);
      sg = _gaussianBlur5x5(_morphCloseGray(gArr, w, h, radius: 3), w, h);
      sb = _gaussianBlur5x5(_morphCloseGray(bArr, w, h, radius: 3), w, h);
      colorGrad = _rgbGradientMag(sr, sg, sb, w, h);
    }

    // Estimate central paper reference color/luminance (80th percentile ignores text & shadows)
    final paperRef = _estimateCentralPaperRef(
      smooth,
      w,
      h,
      rArr: sr,
      gArr: sg,
      bArr: sb,
    );

    final candidates = <({List<Offset> quad, double score})>[];

    void addCandidate(List<Offset> ordered, {double bonus = 1.0}) {
      final score = _scoreQuad(
        ordered,
        w,
        h,
        grad.gx,
        grad.gy,
        grad.mag,
        smooth,
        paperRef,
        sr: sr,
        sg: sg,
        sb: sb,
        colorGrad: colorGrad,
      ) * bonus;
      if (score > 0.0) {
        candidates.add((quad: ordered, score: score));
      }
    }

    void addFromPoints(List<Offset> pts, {double bonus = 1.0}) {
      if (pts.length < 4) return;
      final hull = _convexHull(pts);
      if (hull.length < 4) return;
      final quadPx = _simplifyHullToQuad(hull);
      if (quadPx == null) return;
      final ordered = orderCorners(
        quadPx
            .map(
              (pt) => Offset(
                (pt.dx / (w - 1)).clamp(0.0, 1.0),
                (pt.dy / (h - 1)).clamp(0.0, 1.0),
              ),
            )
            .toList(),
      );
      addCandidate(ordered, bonus: bonus);
    }

    // Strategy 1: Text-erased Canny edge detection + morphological closing
    final edges = _cannyEdgeDetect(smooth, w, h);
    final closedEdges = _dilate3x3(edges, w, h);
    for (final comp in _topEdgeComponents(closedEdges, w, h, maxCount: 5)) {
      addFromPoints(comp, bonus: 1.05);
    }

    // Strategy 2: RGB border-color distance (nails white paper on wood/beige desk
    // even when grayscale luminance is almost identical!)
    if (sr != null && sg != null && sb != null) {
      final mask = _borderColorDistanceMask(sr, sg, sb, w, h);
      final clean = _dilate3x3(_erode3x3(mask, w, h), w, h);
      final colorBoundary = _largestRegionBoundary(clean, w, h);
      if (colorBoundary.length >= 24) {
        addFromPoints(colorBoundary, bonus: 1.18);
      }
    }

    // Strategy 3: Otsu bright-paper segmentation on text-erased grayscale
    final otsuT = _computeOtsuThreshold(smooth);
    final brightMask = List<bool>.generate(w * h, (i) => smooth[i] >= otsuT);
    final brightClean = _dilate3x3(_erode3x3(brightMask, w, h), w, h);
    final brightBoundary = _largestRegionBoundary(brightClean, w, h);
    if (brightBoundary.length >= 24) {
      addFromPoints(brightBoundary, bonus: 1.12);
    }

    // Strategy 4: Shadow-resistant illumination-normalized Otsu
    final normGray = _normalizeIllumination(smooth, w, h);
    final normOtsu = _computeOtsuThreshold(normGray);
    final normMask = List<bool>.generate(w * h, (i) => normGray[i] >= normOtsu);
    final normClean = _dilate3x3(_erode3x3(normMask, w, h), w, h);
    final normBoundary = _largestRegionBoundary(normClean, w, h);
    if (normBoundary.length >= 24) {
      addFromPoints(normBoundary, bonus: 1.10);
    }

    // Strategy 5: Border-median grayscale contrast mask (catches dark cards on light desk)
    final borderMed = _borderMedian(smooth, w, h);
    final borderDiff = List<double>.generate(
      w * h,
      (i) => (smooth[i] - borderMed).abs(),
    );
    final diffT = math.max(18.0, _computeOtsuThreshold(borderDiff));
    final diffMask = List<bool>.generate(w * h, (i) => borderDiff[i] >= diffT);
    final diffClean = _dilate3x3(_erode3x3(diffMask, w, h), w, h);
    final diffBoundary = _largestRegionBoundary(diffClean, w, h);
    if (diffBoundary.length >= 24) {
      addFromPoints(diffBoundary, bonus: 1.08);
    }

    // Strategy 6: Robust inward border-ray straight-line fit
    // Specifically nails close-up full-frame documents (85–100% of frame)
    // and ignores thumbs/fingers holding one side of the page!
    final rayQuad = _detectBorderRayQuad(
      smooth,
      w,
      h,
      paperRef,
      sr: sr,
      sg: sg,
      sb: sb,
    );
    if (rayQuad != null) {
      addCandidate(rayQuad, bonus: 1.25);
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.score.compareTo(a.score));
    return candidates.first;
  }

  /// Scores a candidate quadrilateral by geometry, real gradient edge alignment,
  /// AND inside-vs-outside paper contrast (so interior ruled lines with white
  /// paper on both sides can never beat the real outer boundary of the sheet).
  static double _scoreQuad(
    List<Offset> quad,
    int w,
    int h,
    List<double> gx,
    List<double> gy,
    List<double> mag,
    List<double> smooth,
    ({double r, double g, double b, double lum, bool hasRgb}) paperRef, {
    List<double>? sr,
    List<double>? sg,
    List<double>? sb,
    List<double>? colorGrad,
  }) {
    if (quad.length != 4) return 0.0;
    final area = _polygonArea(quad);
    if (area < 0.08 || area > 1.0) return 0.0;

    // Convexity + perspective-friendly angle check (38°..142°)
    double? sign;
    double angleScore = 1.0;
    for (var i = 0; i < 4; i++) {
      final prev = quad[(i + 3) % 4];
      final curr = quad[i];
      final next = quad[(i + 1) % 4];
      final v1 = prev - curr;
      final v2 = next - curr;
      final len1 = v1.distance;
      final len2 = v2.distance;
      if (len1 < 0.09 || len2 < 0.09) return 0.0;

      final cross = v1.dx * v2.dy - v1.dy * v2.dx;
      if (cross.abs() < 1e-5) return 0.0;
      if (sign == null) {
        sign = cross.sign;
      } else if (cross.sign != sign) {
        return 0.0;
      }

      final cosAngle = ((v1.dx * v2.dx + v1.dy * v2.dy) / (len1 * len2))
          .clamp(-1.0, 1.0);
      final deg = math.acos(cosAngle) * 180.0 / math.pi;
      if (deg < 38.0 || deg > 142.0) return 0.0;
      angleScore *= (1.0 - (deg - 90.0).abs() / 190.0);
    }

    // Quad centroid for unambiguous inward normal orientation
    final qcx = (quad[0].dx + quad[1].dx + quad[2].dx + quad[3].dx) * 0.25 * (w - 1);
    final qcy = (quad[0].dy + quad[1].dy + quad[2].dy + quad[3].dy) * 0.25 * (h - 1);

    double totalEdgeSupport = 0.0;
    double totalContrastScore = 0.0;
    int validSides = 0;
    int interiorSides = 0;
    int contrastFailedSides = 0;
    const samplesPerSide = 16;

    for (var s = 0; s < 4; s++) {
      final p0 = Offset(quad[s].dx * (w - 1), quad[s].dy * (h - 1));
      final p1 = Offset(
        quad[(s + 1) % 4].dx * (w - 1),
        quad[(s + 1) % 4].dy * (h - 1),
      );
      final dir = p1 - p0;
      final len = dir.distance;
      if (len < 4) return 0.0;

      // Inward normal pointing toward quad centroid
      var nx = -dir.dy / len;
      var ny = dir.dx / len;
      final mx = (p0.dx + p1.dx) * 0.5;
      final my = (p0.dy + p1.dy) * 0.5;
      if ((qcx - mx) * nx + (qcy - my) * ny < 0) {
        nx = -nx;
        ny = -ny;
      }

      // Check how many samples sit right on the frame border (no background outside)
      int onBorderCount = 0;
      int hits = 0;
      double sideSum = 0;
      final insideVals = <double>[];
      final outsideVals = <double>[];
      final stepDiffs = <double>[];

      for (var k = 1; k < samplesPerSide; k++) {
        final t = k / samplesPerSide;
        final cx = p0.dx + dir.dx * t;
        final cy = p0.dy + dir.dy * t;

        final outX = cx - nx * 5.0;
        final outY = cy - ny * 5.0;
        final onBorder = outX < 0 || outX >= w || outY < 0 || outY >= h;

        if (onBorder) {
          onBorderCount++;
          final ix = (cx + nx * 3.0).round().clamp(1, w - 2);
          final iy = (cy + ny * 3.0).round().clamp(1, h - 2);
          insideVals.add(smooth[iy * w + ix]);
          continue;
        }

        // Check a small +/- 2px band along the edge normal for gradient support
        double bestG = 0.0;
        for (var off = -2; off <= 2; off++) {
          final sx = (cx + nx * off).round().clamp(1, w - 2);
          final sy = (cy + ny * off).round().clamp(1, h - 2);
          final idx = sy * w + sx;
          final aligned = (gx[idx] * nx + gy[idx] * ny).abs();
          final gVal = colorGrad != null
              ? math.max(aligned, colorGrad[idx] * 0.75)
              : math.max(aligned, mag[idx] * 0.5);
          if (gVal > bestG) bestG = gVal;
        }
        sideSum += math.min(120.0, bestG);
        if (bestG > 14.0) hits++;

        // Inside-vs-outside contrast step check (defeats interior ruled lines!)
        final ix = (cx + nx * 5.0).round().clamp(0, w - 1);
        final iy = (cy + ny * 5.0).round().clamp(0, h - 1);
        final ox = outX.round().clamp(0, w - 1);
        final oy = outY.round().clamp(0, h - 1);
        final iIdx = iy * w + ix;
        final oIdx = oy * w + ox;
        final iL = smooth[iIdx];
        final oL = smooth[oIdx];
        insideVals.add(iL);
        outsideVals.add(oL);
        if (sr != null && sg != null && sb != null) {
          final dr = sr[iIdx] - sr[oIdx];
          final dg = sg[iIdx] - sg[oIdx];
          final db = sb[iIdx] - sb[oIdx];
          stepDiffs.add(math.sqrt(dr * dr + dg * dg + db * db));
        } else {
          stepDiffs.add((iL - oL).abs());
        }
      }

      // Side lies along the image frame edge (close-up scan touching frame)
      final borderRatio = onBorderCount / (samplesPerSide - 1);
      if (borderRatio >= 0.6) {
        validSides++;
        totalEdgeSupport += 0.62;
        totalContrastScore += 0.62;
        continue;
      }

      interiorSides++;
      final interiorSamples = (samplesPerSide - 1) - onBorderCount;
      final sideSupport = interiorSamples > 0
          ? sideSum / (interiorSamples * 120.0)
          : 0.0;

      // Robust step contrast: if BOTH inside & outside match white paper,
      // this is an interior printed line or table border, NOT the paper edge!
      stepDiffs.sort();
      final medStep = stepDiffs.isEmpty
          ? 0.0
          : stepDiffs[(stepDiffs.length * 0.55).floor().clamp(0, stepDiffs.length - 1)];
      final p75Step = stepDiffs.isEmpty
          ? 0.0
          : stepDiffs[(stepDiffs.length * 0.75).floor().clamp(0, stepDiffs.length - 1)];

      insideVals.sort();
      outsideVals.sort();
      final inLum = insideVals.isEmpty
          ? 0.0
          : insideVals[(insideVals.length * 0.6).floor().clamp(0, insideVals.length - 1)];
      final outLum = outsideVals.isEmpty
          ? 0.0
          : outsideVals[(outsideVals.length * 0.5).floor().clamp(0, outsideVals.length - 1)];

      final bothBrightPaper =
          inLum >= paperRef.lum * 0.74 && outLum >= paperRef.lum * 0.74 && medStep < 26.0;
      if (bothBrightPaper || (medStep < 14.0 && p75Step < 24.0)) {
        contrastFailedSides++;
      }

      final contrastScore = (math.max(medStep, p75Step * 0.8) / 70.0).clamp(0.0, 1.0);
      totalEdgeSupport += sideSupport;
      totalContrastScore += contrastScore;
      if (hits >= (interiorSamples * 0.32).floor() && !bothBrightPaper) {
        validSides++;
      }
    }

    // Reject quads where interior sides cut straight across white paper (e.g. ruled lines!)
    if (contrastFailedSides > 0) return 0.0;
    if (validSides < 3 && interiorSides >= 3) return 0.0;

    final avgEdgeSupport = (totalEdgeSupport / 4.0).clamp(0.05, 1.0);
    final avgContrast = (totalContrastScore / 4.0).clamp(0.05, 1.0);
    return math.pow(area, 0.72) *
        (0.25 + 0.35 * avgEdgeSupport + 0.40 * avgContrast) *
        (0.55 + 0.45 * angleScore);
  }

  /// Centroid-angle clockwise corner ordering (bowtie-proof for any tilt):
  /// sorts vertices clockwise around centroid, then rotates so index 0 is the
  /// corner closest to (0, 0) [topLeft, topRight, bottomRight, bottomLeft].
  static List<Offset> orderCorners(List<Offset> pts) {
    if (pts.length != 4) return defaultCorners;
    final cx = (pts[0].dx + pts[1].dx + pts[2].dx + pts[3].dx) / 4.0;
    final cy = (pts[0].dy + pts[1].dy + pts[2].dy + pts[3].dy) / 4.0;

    final sorted = List<Offset>.from(pts)
      ..sort((a, b) {
        final angA = math.atan2(a.dy - cy, a.dx - cx);
        final angB = math.atan2(b.dy - cy, b.dx - cx);
        return angA.compareTo(angB);
      });

    // Find vertex closest to top-left corner (0, 0)
    var tlIdx = 0;
    var bestSum = sorted[0].dx + sorted[0].dy;
    for (var i = 1; i < 4; i++) {
      final s = sorted[i].dx + sorted[i].dy;
      if (s < bestSum) {
        bestSum = s;
        tlIdx = i;
      }
    }

    return List<Offset>.generate(4, (i) => sorted[(tlIdx + i) % 4]);
  }

  /// Greedy minimum-area-loss convex hull simplification (Visvalingam-Whyatt).
  /// Guaranteed to produce EXACTLY 4 vertices regardless of rotation angle or
  /// small rounded/noisy edge bumps.
  static List<Offset>? _simplifyHullToQuad(List<Offset> hull) {
    if (hull.length < 4) return null;
    if (hull.length == 4) return hull;

    final pts = List<Offset>.from(hull);
    while (pts.length > 4) {
      var minIdx = 0;
      var minArea = double.infinity;
      final n = pts.length;
      for (var i = 0; i < n; i++) {
        final prev = pts[(i + n - 1) % n];
        final curr = pts[i];
        final next = pts[(i + 1) % n];
        // Area of triangle (prev, curr, next) removed if we drop curr
        final triArea = ((curr.dx - prev.dx) * (next.dy - prev.dy) -
                (curr.dy - prev.dy) * (next.dx - prev.dx))
            .abs() *
            0.5;
        if (triArea < minArea) {
          minArea = triArea;
          minIdx = i;
        }
      }
      pts.removeAt(minIdx);
    }
    return pts;
  }

  /// Separable grayscale morphological closing (dilation followed by erosion).
  /// Erases dark ink/text lines inside white paper while preserving outer edges.
  static List<double> _morphCloseGray(
    List<double> src,
    int w,
    int h, {
    int radius = 3,
  }) {
    final dilH = List<double>.filled(w * h, 0);
    final dil = List<double>.filled(w * h, 0);
    for (var y = 0; y < h; y++) {
      final row = y * w;
      for (var x = 0; x < w; x++) {
        var m = 0.0;
        final x0 = math.max(0, x - radius);
        final x1 = math.min(w - 1, x + radius);
        for (var xx = x0; xx <= x1; xx++) {
          final v = src[row + xx];
          if (v > m) m = v;
        }
        dilH[row + x] = m;
      }
    }
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - radius);
      final y1 = math.min(h - 1, y + radius);
      for (var x = 0; x < w; x++) {
        var m = 0.0;
        for (var yy = y0; yy <= y1; yy++) {
          final v = dilH[yy * w + x];
          if (v > m) m = v;
        }
        dil[y * w + x] = m;
      }
    }

    final eroH = List<double>.filled(w * h, 0);
    final ero = List<double>.filled(w * h, 0);
    for (var y = 0; y < h; y++) {
      final row = y * w;
      for (var x = 0; x < w; x++) {
        var m = 255.0;
        final x0 = math.max(0, x - radius);
        final x1 = math.min(w - 1, x + radius);
        for (var xx = x0; xx <= x1; xx++) {
          final v = dil[row + xx];
          if (v < m) m = v;
        }
        eroH[row + x] = m;
      }
    }
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - radius);
      final y1 = math.min(h - 1, y + radius);
      for (var x = 0; x < w; x++) {
        var m = 255.0;
        for (var yy = y0; yy <= y1; yy++) {
          final v = eroH[yy * w + x];
          if (v < m) m = v;
        }
        ero[y * w + x] = m;
      }
    }
    return ero;
  }

  /// Normalizes uneven shadows by dividing each pixel by a wide box-blur
  /// illumination estimate.
  static List<double> _normalizeIllumination(List<double> src, int w, int h) {
    final integral = Float64List(w * h);
    for (var y = 0; y < h; y++) {
      double rowSum = 0;
      final row = y * w;
      for (var x = 0; x < w; x++) {
        rowSum += src[row + x];
        integral[row + x] = y == 0 ? rowSum : integral[row + x - w] + rowSum;
      }
    }
    final rad = math.max(16, (math.min(w, h) / 6).round());
    final out = List<double>.filled(w * h, 0);
    for (var y = 0; y < h; y++) {
      final y1 = math.max(0, y - rad);
      final y2 = math.min(h - 1, y + rad);
      for (var x = 0; x < w; x++) {
        final x1 = math.max(0, x - rad);
        final x2 = math.min(w - 1, x + rad);
        final count = (x2 - x1 + 1) * (y2 - y1 + 1);
        var sum = integral[y2 * w + x2];
        if (y1 > 0) sum -= integral[(y1 - 1) * w + x2];
        if (x1 > 0) sum -= integral[y2 * w + (x1 - 1)];
        if (x1 > 0 && y1 > 0) sum += integral[(y1 - 1) * w + (x1 - 1)];
        final bg = math.max(24.0, sum / count);
        out[y * w + x] = ((src[y * w + x] / bg) * 200.0).clamp(0.0, 255.0);
      }
    }
    return out;
  }

  /// Foreground mask using Euclidean RGB distance from the outer desk border.
  static List<bool> _borderColorDistanceMask(
    List<double> rArr,
    List<double> gArr,
    List<double> bArr,
    int w,
    int h,
  ) {
    final rs = <double>[];
    final gs = <double>[];
    final bs = <double>[];
    for (var x = 0; x < w; x += 2) {
      rs.add(rArr[x]);
      gs.add(gArr[x]);
      bs.add(bArr[x]);
      final bi = (h - 1) * w + x;
      rs.add(rArr[bi]);
      gs.add(gArr[bi]);
      bs.add(bArr[bi]);
    }
    for (var y = 0; y < h; y += 2) {
      final li = y * w;
      rs.add(rArr[li]);
      gs.add(gArr[li]);
      bs.add(bArr[li]);
      final ri = y * w + (w - 1);
      rs.add(rArr[ri]);
      gs.add(gArr[ri]);
      bs.add(bArr[ri]);
    }
    rs.sort();
    gs.sort();
    bs.sort();
    final medR = rs[rs.length ~/ 2];
    final medG = gs[gs.length ~/ 2];
    final medB = bs[bs.length ~/ 2];

    final dist = List<double>.filled(w * h, 0);
    final borderDists = <double>[];
    for (var y = 0; y < h; y++) {
      final row = y * w;
      for (var x = 0; x < w; x++) {
        final dr = rArr[row + x] - medR;
        final dg = gArr[row + x] - medG;
        final db = bArr[row + x] - medB;
        final d = math.sqrt(dr * dr + dg * dg + db * db);
        dist[row + x] = d;
        if (x < 3 || x >= w - 3 || y < 3 || y >= h - 3) {
          borderDists.add(d);
        }
      }
    }
    borderDists.sort();
    final noise = borderDists[(borderDists.length * 0.7).floor().clamp(0, borderDists.length - 1)];
    final t = math.max(24.0, math.min(68.0, noise * 2.4 + 12.0));
    return List<bool>.generate(w * h, (i) => dist[i] >= t);
  }

  static double _borderMedian(List<double> gray, int w, int h) {
    final samples = <double>[];
    for (var x = 0; x < w; x += 2) {
      samples.add(gray[x]);
      samples.add(gray[(h - 1) * w + x]);
    }
    for (var y = 0; y < h; y += 2) {
      samples.add(gray[y * w]);
      samples.add(gray[y * w + (w - 1)]);
    }
    samples.sort();
    return samples[samples.length ~/ 2];
  }

  /// Estimates the clean paper color/brightness from the central 30–70% region
  /// using the 80th percentile so text, ruled lines, stamps, and edge thumbs
  /// are completely ignored.
  static ({double r, double g, double b, double lum, bool hasRgb})
      _estimateCentralPaperRef(
    List<double> gray,
    int w,
    int h, {
    List<double>? rArr,
    List<double>? gArr,
    List<double>? bArr,
  }) {
    final x0 = (w * 0.25).round();
    final x1 = (w * 0.75).round();
    final y0 = (h * 0.25).round();
    final y1 = (h * 0.75).round();
    final ls = <double>[];
    final rs = <double>[];
    final gs = <double>[];
    final bs = <double>[];
    final hasRgb = rArr != null && gArr != null && bArr != null;

    for (var y = y0; y < y1; y += 2) {
      final row = y * w;
      for (var x = x0; x < x1; x += 2) {
        ls.add(gray[row + x]);
        if (hasRgb) {
          rs.add(rArr[row + x]);
          gs.add(gArr[row + x]);
          bs.add(bArr[row + x]);
        }
      }
    }
    ls.sort();
    final lum = ls.isEmpty
        ? 220.0
        : ls[(ls.length * 0.80).floor().clamp(0, ls.length - 1)];
    if (!hasRgb) {
      return (r: lum, g: lum, b: lum, lum: lum, hasRgb: false);
    }
    rs.sort();
    gs.sort();
    bs.sort();
    final pIdx = (rs.length * 0.80).floor().clamp(0, rs.length - 1);
    return (
      r: rs[pIdx],
      g: gs[pIdx],
      b: bs[pIdx],
      lum: lum,
      hasRgb: true,
    );
  }

  /// Shoots parallel rays inward from all 4 image borders and robustly fits
  /// straight lines (Theil-Sen median slope + trimmed least-squares) to the
  /// first sustained paper pixels. Excels on close-up full-frame documents
  /// and completely ignores thumbs/fingers holding one side of the page.
  static List<Offset>? _detectBorderRayQuad(
    List<double> smooth,
    int w,
    int h,
    ({double r, double g, double b, double lum, bool hasRgb}) ref, {
    List<double>? sr,
    List<double>? sg,
    List<double>? sb,
  }) {
    if (ref.lum < 85.0) return null;
    final hasRgb = ref.hasRgb && sr != null && sg != null && sb != null;
    final safeRefLum = math.max(1.0, ref.lum);
    final pr = ref.r / safeRefLum;
    final pg = ref.g / safeRefLum;
    final pb = ref.b / safeRefLum;

    bool isPaper(int x, int y) {
      final idx = y * w + x;
      final lum = smooth[idx];
      if (lum < ref.lum * 0.56) return false;
      if (!hasRgb) return true;
      final denom = math.max(1.0, lum);
      final cr = sr[idx] / denom;
      final cg = sg[idx] / denom;
      final cb = sb[idx] / denom;
      final chromaDiff = (cr - pr).abs() + (cg - pg).abs() + (cb - pb).abs();
      return chromaDiff <= 0.30;
    }

    const numRays = 36;
    const minRun = 4;

    // Fit d(u) = m * u + b for each side, where u is normalized [0..1] along side
    // and d is distance inward from border in normalized [0..1] frame coords.
    final topPts = <Offset>[];
    final botPts = <Offset>[];
    final maxDy = (h * 0.38).round();
    for (var i = 0; i < numRays; i++) {
      final u = 0.08 + 0.84 * (i / (numRays - 1));
      final x = (u * (w - 1)).round().clamp(0, w - 1);

      var run = 0;
      double? hitTop;
      for (var y = 0; y < maxDy; y++) {
        if (isPaper(x, y)) {
          run++;
          if (run >= minRun) {
            hitTop = (y - minRun + 1) / (h - 1);
            break;
          }
        } else {
          run = 0;
        }
      }
      if (hitTop != null) topPts.add(Offset(u, hitTop));

      run = 0;
      double? hitBot;
      for (var d = 0; d < maxDy; d++) {
        final y = h - 1 - d;
        if (isPaper(x, y)) {
          run++;
          if (run >= minRun) {
            hitBot = (d - minRun + 1) / (h - 1);
            break;
          }
        } else {
          run = 0;
        }
      }
      if (hitBot != null) botPts.add(Offset(u, hitBot));
    }

    final leftPts = <Offset>[];
    final rightPts = <Offset>[];
    final maxDx = (w * 0.38).round();
    for (var i = 0; i < numRays; i++) {
      final v = 0.08 + 0.84 * (i / (numRays - 1));
      final y = (v * (h - 1)).round().clamp(0, h - 1);

      var run = 0;
      double? hitLeft;
      for (var x = 0; x < maxDx; x++) {
        if (isPaper(x, y)) {
          run++;
          if (run >= minRun) {
            hitLeft = (x - minRun + 1) / (w - 1);
            break;
          }
        } else {
          run = 0;
        }
      }
      if (hitLeft != null) leftPts.add(Offset(v, hitLeft));

      run = 0;
      double? hitRight;
      for (var d = 0; d < maxDx; d++) {
        final x = w - 1 - d;
        if (isPaper(x, y)) {
          run++;
          if (run >= minRun) {
            hitRight = (d - minRun + 1) / (w - 1);
            break;
          }
        } else {
          run = 0;
        }
      }
      if (hitRight != null) rightPts.add(Offset(v, hitRight));
    }

    final topLine = _fitRobustEdgeLine(topPts);
    final botLine = _fitRobustEdgeLine(botPts);
    final leftLine = _fitRobustEdgeLine(leftPts);
    final rightLine = _fitRobustEdgeLine(rightPts);
    if (topLine == null || botLine == null || leftLine == null || rightLine == null) {
      return null;
    }

    // Convert into explicit 2D lines:
    // Top:    y = mT * x + bT
    // Bottom: y = (1 - bB) - mB * x
    // Left:   x = mL * y + bL
    // Right:  x = (1 - bR) - mR * y
    Offset intersectHorizVert(double my, double by, double mx, double bx) {
      final denom = 1.0 - my * mx;
      if (denom.abs() < 1e-4) {
        return Offset(bx.clamp(0.0, 1.0), by.clamp(0.0, 1.0));
      }
      final x = (mx * by + bx) / denom;
      final y = my * x + by;
      return Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
    }

    final tl = intersectHorizVert(topLine.m, topLine.b, leftLine.m, leftLine.b);
    final tr = intersectHorizVert(topLine.m, topLine.b, -rightLine.m, 1.0 - rightLine.b);
    final br = intersectHorizVert(-botLine.m, 1.0 - botLine.b, -rightLine.m, 1.0 - rightLine.b);
    final bl = intersectHorizVert(-botLine.m, 1.0 - botLine.b, leftLine.m, leftLine.b);

    return orderCorners([tl, tr, br, bl]);
  }

  /// Robust Theil-Sen median slope + trimmed least-squares fit for edge rays.
  static ({double m, double b})? _fitRobustEdgeLine(List<Offset> pts) {
    if (pts.length < 8) return null;

    // If nearly all rays start immediately on paper at the frame edge, keep border flush
    final atEdge = pts.where((p) => p.dy <= 0.008).length;
    if (atEdge >= pts.length * 0.72) {
      return (m: 0.0, b: 0.0);
    }

    // Ignore exact-border rays only when a clear majority found an interior edge
    final interior = pts.where((p) => p.dy > 0.008).toList();
    final usePts = interior.length >= pts.length * 0.55 ? interior : pts;

    final slopes = <double>[];
    for (var i = 0; i < usePts.length; i++) {
      for (var j = i + 1; j < usePts.length; j++) {
        final dx = usePts[j].dx - usePts[i].dx;
        if (dx.abs() < 0.14) continue;
        final s = (usePts[j].dy - usePts[i].dy) / dx;
        if (s.abs() <= 0.65) slopes.add(s);
      }
    }
    if (slopes.isEmpty) return (m: 0.0, b: 0.0);
    slopes.sort();
    final medM = slopes[slopes.length ~/ 2];

    final intercepts = usePts.map((p) => p.dy - medM * p.dx).toList()..sort();
    final medB = intercepts[intercepts.length ~/ 2];

    // Trimmed OLS on inliers (rejects thumb/finger bumps & corner noise!)
    final inliers = usePts
        .where((p) => (p.dy - (medM * p.dx + medB)).abs() <= 0.025)
        .toList();
    if (inliers.length < 5) {
      return (m: medM, b: medB);
    }

    double sx = 0, sy = 0, sxx = 0, sxy = 0;
    for (final p in inliers) {
      sx += p.dx;
      sy += p.dy;
      sxx += p.dx * p.dx;
      sxy += p.dx * p.dy;
    }
    final n = inliers.length.toDouble();
    final denom = n * sxx - sx * sx;
    if (denom.abs() < 1e-6) {
      return (m: medM, b: medB);
    }
    final m = ((n * sxy - sx * sy) / denom).clamp(-0.65, 0.65);
    final b = (sy - m * sx) / n;
    return (m: m, b: b);
  }

  static ({List<double> gx, List<double> gy, List<double> mag}) _sobelGradients(
    List<double> gray,
    int w,
    int h,
  ) {
    final gx = List<double>.filled(w * h, 0);
    final gy = List<double>.filled(w * h, 0);
    final mag = List<double>.filled(w * h, 0);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final tl = gray[(y - 1) * w + (x - 1)];
        final tc = gray[(y - 1) * w + x];
        final tr = gray[(y - 1) * w + (x + 1)];
        final ml = gray[y * w + (x - 1)];
        final mr = gray[y * w + (x + 1)];
        final bl = gray[(y + 1) * w + (x - 1)];
        final bc = gray[(y + 1) * w + x];
        final br = gray[(y + 1) * w + (x + 1)];
        final dx = -tl + tr - 2 * ml + 2 * mr - bl + br;
        final dy = -tl - 2 * tc - tr + bl + 2 * bc + br;
        final idx = y * w + x;
        gx[idx] = dx;
        gy[idx] = dy;
        mag[idx] = math.sqrt(dx * dx + dy * dy);
      }
    }
    return (gx: gx, gy: gy, mag: mag);
  }

  static List<double> _rgbGradientMag(
    List<double> rArr,
    List<double> gArr,
    List<double> bArr,
    int w,
    int h,
  ) {
    final out = List<double>.filled(w * h, 0);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final idx = y * w + x;
        final drx = rArr[idx + 1] - rArr[idx - 1];
        final dry = rArr[idx + w] - rArr[idx - w];
        final dgx = gArr[idx + 1] - gArr[idx - 1];
        final dgy = gArr[idx + w] - gArr[idx - w];
        final dbx = bArr[idx + 1] - bArr[idx - 1];
        final dby = bArr[idx + w] - bArr[idx - w];
        final mR = math.sqrt(drx * drx + dry * dry);
        final mG = math.sqrt(dgx * dgx + dgy * dgy);
        final mB = math.sqrt(dbx * dbx + dby * dby);
        out[idx] = math.max(mR, math.max(mG, mB)) * 2.0;
      }
    }
    return out;
  }

  static double _computeOtsuThreshold(List<double> gray) {
    final hist = List<int>.filled(256, 0);
    for (final v in gray) {
      hist[v.round().clamp(0, 255)]++;
    }
    final total = gray.length;
    double sumAll = 0;
    for (var i = 0; i < 256; i++) {
      sumAll += i * hist[i];
    }

    double sumB = 0;
    int wB = 0;
    double maxVar = 0;
    int bestT = 128;

    for (var t = 0; t < 256; t++) {
      wB += hist[t];
      if (wB == 0) continue;
      final wF = total - wB;
      if (wF == 0) break;
      sumB += t * hist[t];
      final mB = sumB / wB;
      final mF = (sumAll - sumB) / wF;
      final varBetween = wB.toDouble() * wF.toDouble() * (mB - mF) * (mB - mF);
      if (varBetween > maxVar) {
        maxVar = varBetween;
        bestT = t;
      }
    }
    return bestT.toDouble();
  }

  static List<List<Offset>> _topEdgeComponents(
    List<bool> edges,
    int w,
    int h, {
    int maxCount = 5,
  }) {
    final visited = List<bool>.filled(w * h, false);
    final scored = <({List<Offset> pts, double score})>[];

    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final start = y * w + x;
        if (!edges[start] || visited[start]) continue;
        final queue = <int>[start];
        visited[start] = true;
        final pts = <Offset>[];
        var minX = x, maxX = x, minY = y, maxY = y;

        while (queue.isNotEmpty) {
          final idx = queue.removeLast();
          final cx = idx % w;
          final cy = idx ~/ w;
          pts.add(Offset(cx.toDouble(), cy.toDouble()));
          if (cx < minX) minX = cx;
          if (cx > maxX) maxX = cx;
          if (cy < minY) minY = cy;
          if (cy > maxY) maxY = cy;

          for (var dy = -1; dy <= 1; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
              final nx = cx + dx;
              final ny = cy + dy;
              if (nx < 1 || nx >= w - 1 || ny < 1 || ny >= h - 1) continue;
              final nIdx = ny * w + nx;
              if (edges[nIdx] && !visited[nIdx]) {
                visited[nIdx] = true;
                queue.add(nIdx);
              }
            }
          }
        }

        final boxArea = ((maxX - minX) * (maxY - minY)).toDouble();
        if (pts.length >= 40 && boxArea > w * h * 0.08) {
          scored.add((pts: pts, score: boxArea));
        }
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(maxCount).map((e) => e.pts).toList();
  }

  static List<Offset> _largestRegionBoundary(List<bool> mask, int w, int h) {
    final visited = List<bool>.filled(w * h, false);
    List<Offset> bestBoundary = const [];
    var bestArea = 0;

    for (var y = 1; y < h - 1; y += 2) {
      for (var x = 1; x < w - 1; x += 2) {
        final start = y * w + x;
        if (!mask[start] || visited[start]) continue;

        final queue = <int>[start];
        visited[start] = true;
        final boundary = <Offset>[];
        var area = 0;

        while (queue.isNotEmpty) {
          final idx = queue.removeLast();
          final cx = idx % w;
          final cy = idx ~/ w;
          area++;

          var isBoundary = false;
          for (var dy = -1; dy <= 1; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
              if (dx == 0 && dy == 0) continue;
              final nx = cx + dx;
              final ny = cy + dy;
              if (nx < 0 || nx >= w || ny < 0 || ny >= h) {
                isBoundary = true;
                continue;
              }
              final nIdx = ny * w + nx;
              if (!mask[nIdx]) {
                isBoundary = true;
              } else if (!visited[nIdx]) {
                visited[nIdx] = true;
                queue.add(nIdx);
              }
            }
          }
          if (isBoundary) {
            boundary.add(Offset(cx.toDouble(), cy.toDouble()));
          }
        }

        if (area > bestArea &&
            area >= (w * h * 0.08) &&
            area <= (w * h * 0.996)) {
          bestArea = area;
          bestBoundary = boundary;
        }
      }
    }
    return bestBoundary;
  }

  /// Applies exact perspective warp transform to flatten the 4-corner region
  /// into a clean top-down rectangular image using bilinear interpolation.
  static img.Image perspectiveWarp(
    img.Image source,
    List<Offset> normalizedCorners,
  ) {
    if (normalizedCorners.length != 4) return source;
    final ordered = orderCorners(normalizedCorners);
    final sw = source.width.toDouble();
    final sh = source.height.toDouble();

    final isFull = (ordered[0].dx < 0.005 &&
        ordered[0].dy < 0.005 &&
        ordered[1].dx > 0.995 &&
        ordered[1].dy < 0.005 &&
        ordered[2].dx > 0.995 &&
        ordered[2].dy > 0.995 &&
        ordered[3].dx < 0.005 &&
        ordered[3].dy > 0.995);
    if (isFull) return img.Image.from(source);

    final srcPts = ordered
        .map(
          (c) => Offset(
            c.dx.clamp(0.0, 1.0) * (sw - 1),
            c.dy.clamp(0.0, 1.0) * (sh - 1),
          ),
        )
        .toList();

    final topW = (srcPts[1] - srcPts[0]).distance;
    final botW = (srcPts[2] - srcPts[3]).distance;
    final leftH = (srcPts[3] - srcPts[0]).distance;
    final rightH = (srcPts[2] - srcPts[1]).distance;

    final outW = math.max(100, math.max(topW, botW).round());
    final outH = math.max(100, math.max(leftH, rightH).round());

    final dstPts = <Offset>[
      const Offset(0, 0),
      Offset(outW - 1.0, 0),
      Offset(outW - 1.0, outH - 1.0),
      Offset(0, outH - 1.0),
    ];

    final hInv = _computeHomography(dstPts, srcPts);
    if (hInv == null) return img.Image.from(source);

    final out = img.Image(width: outW, height: outH);
    final maxX = source.width - 1;
    final maxY = source.height - 1;

    for (var y = 0; y < outH; y++) {
      final h01y = hInv[1] * y + hInv[2];
      final h11y = hInv[4] * y + hInv[5];
      final h21y = hInv[7] * y + hInv[8];
      for (var x = 0; x < outW; x++) {
        final denom = hInv[6] * x + h21y;
        if (denom.abs() < 1e-9) continue;
        final sx = (hInv[0] * x + h01y) / denom;
        final sy = (hInv[3] * x + h11y) / denom;

        final x0 = sx.floor().clamp(0, maxX);
        final y0 = sy.floor().clamp(0, maxY);
        final x1 = (x0 + 1).clamp(0, maxX);
        final y1 = (y0 + 1).clamp(0, maxY);
        final dx = (sx - x0).clamp(0.0, 1.0);
        final dy = (sy - y0).clamp(0.0, 1.0);

        final p00 = source.getPixel(x0, y0);
        final p10 = source.getPixel(x1, y0);
        final p01 = source.getPixel(x0, y1);
        final p11 = source.getPixel(x1, y1);

        final w00 = (1 - dx) * (1 - dy);
        final w10 = dx * (1 - dy);
        final w01 = (1 - dx) * dy;
        final w11 = dx * dy;

        final r = (p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11)
            .round()
            .clamp(0, 255);
        final g = (p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11)
            .round()
            .clamp(0, 255);
        final b = (p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11)
            .round()
            .clamp(0, 255);

        out.setPixelRgb(x, y, r, g, b);
      }
    }

    return out;
  }

  static List<double>? _computeHomography(List<Offset> src, List<Offset> dst) {
    final a = List.generate(8, (_) => List<double>.filled(9, 0));
    for (var i = 0; i < 4; i++) {
      final sx = src[i].dx;
      final sy = src[i].dy;
      final dx = dst[i].dx;
      final dy = dst[i].dy;

      final r1 = i * 2;
      a[r1][0] = sx;
      a[r1][1] = sy;
      a[r1][2] = 1;
      a[r1][6] = -dx * sx;
      a[r1][7] = -dx * sy;
      a[r1][8] = dx;

      final r2 = r1 + 1;
      a[r2][3] = sx;
      a[r2][4] = sy;
      a[r2][5] = 1;
      a[r2][6] = -dy * sx;
      a[r2][7] = -dy * sy;
      a[r2][8] = dy;
    }

    for (var col = 0; col < 8; col++) {
      var pivot = col;
      var maxVal = a[col][col].abs();
      for (var row = col + 1; row < 8; row++) {
        final v = a[row][col].abs();
        if (v > maxVal) {
          maxVal = v;
          pivot = row;
        }
      }
      if (maxVal < 1e-10) return null;
      if (pivot != col) {
        final tmp = a[col];
        a[col] = a[pivot];
        a[pivot] = tmp;
      }
      final div = a[col][col];
      for (var k = col; k < 9; k++) {
        a[col][k] /= div;
      }
      for (var row = 0; row < 8; row++) {
        if (row == col) continue;
        final factor = a[row][col];
        for (var k = col; k < 9; k++) {
          a[row][k] -= factor * a[col][k];
        }
      }
    }

    return [
      a[0][8], a[1][8], a[2][8],
      a[3][8], a[4][8], a[5][8],
      a[6][8], a[7][8], 1.0,
    ];
  }

  static List<double> _gaussianBlur5x5(List<double> src, int w, int h) {
    const kernel = [1, 4, 6, 4, 1];
    final tmp = List<double>.filled(w * h, 0);
    final dst = List<double>.filled(w * h, 0);

    for (var y = 0; y < h; y++) {
      final row = y * w;
      for (var x = 0; x < w; x++) {
        double sum = 0;
        for (var k = -2; k <= 2; k++) {
          final xx = (x + k).clamp(0, w - 1);
          sum += src[row + xx] * kernel[k + 2];
        }
        tmp[row + x] = sum / 16.0;
      }
    }

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        double sum = 0;
        for (var k = -2; k <= 2; k++) {
          final yy = (y + k).clamp(0, h - 1);
          sum += tmp[yy * w + x] * kernel[k + 2];
        }
        dst[y * w + x] = sum / 16.0;
      }
    }
    return dst;
  }

  static List<bool> _cannyEdgeDetect(List<double> gray, int w, int h) {
    final g = _sobelGradients(gray, w, h);
    final mag = g.mag;

    final dir = List<int>.filled(w * h, 0);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final idx = y * w + x;
        var angle = math.atan2(g.gy[idx], g.gx[idx]) * 180 / math.pi;
        if (angle < 0) angle += 180;
        if (angle < 22.5 || angle >= 157.5) {
          dir[idx] = 0;
        } else if (angle < 67.5) {
          dir[idx] = 1;
        } else if (angle < 112.5) {
          dir[idx] = 2;
        } else {
          dir[idx] = 3;
        }
      }
    }

    final nms = List<double>.filled(w * h, 0);
    final nonZero = <double>[];
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final idx = y * w + x;
        final m = mag[idx];
        if (m == 0) continue;
        double n1 = 0;
        double n2 = 0;
        switch (dir[idx]) {
          case 0:
            n1 = mag[idx - 1];
            n2 = mag[idx + 1];
          case 1:
            n1 = mag[(y - 1) * w + (x + 1)];
            n2 = mag[(y + 1) * w + (x - 1)];
          case 2:
            n1 = mag[(y - 1) * w + x];
            n2 = mag[(y + 1) * w + x];
          default:
            n1 = mag[(y - 1) * w + (x - 1)];
            n2 = mag[(y + 1) * w + (x + 1)];
        }
        if (m >= n1 && m >= n2) {
          nms[idx] = m;
          if (m > 8) nonZero.add(m);
        }
      }
    }

    if (nonZero.isEmpty) return List<bool>.filled(w * h, false);
    nonZero.sort();
    // Use 58th percentile on text-erased image so soft paper edges stay strong
    final pct = nonZero[(nonZero.length * 0.58).floor().clamp(0, nonZero.length - 1)];
    final high = math.max(22.0, math.min(90.0, pct));
    final low = high * 0.40;

    final state = List<int>.filled(w * h, 0);
    final stack = <int>[];
    for (var i = 0; i < nms.length; i++) {
      if (nms[i] >= high) {
        state[i] = 2;
        stack.add(i);
      } else if (nms[i] >= low) {
        state[i] = 1;
      }
    }

    while (stack.isNotEmpty) {
      final idx = stack.removeLast();
      final x = idx % w;
      final y = idx ~/ w;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final nx = x + dx;
          final ny = y + dy;
          if (nx <= 0 || nx >= w - 1 || ny <= 0 || ny >= h - 1) continue;
          final nIdx = ny * w + nx;
          if (state[nIdx] == 1) {
            state[nIdx] = 2;
            stack.add(nIdx);
          }
        }
      }
    }

    return List<bool>.generate(w * h, (i) => state[i] == 2);
  }

  static List<bool> _dilate3x3(List<bool> src, int w, int h) {
    final out = List<bool>.filled(w * h, false);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        if (!src[y * w + x]) continue;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            out[(y + dy) * w + (x + dx)] = true;
          }
        }
      }
    }
    return out;
  }

  static List<bool> _erode3x3(List<bool> src, int w, int h) {
    final out = List<bool>.filled(w * h, false);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        var allTrue = true;
        for (var dy = -1; dy <= 1 && allTrue; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            if (!src[(y + dy) * w + (x + dx)]) {
              allTrue = false;
              break;
            }
          }
        }
        out[y * w + x] = allTrue;
      }
    }
    return out;
  }

  static List<Offset> _convexHull(List<Offset> points) {
    if (points.length <= 3) return List<Offset>.from(points);
    final pts = List<Offset>.from(points)
      ..sort((a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));

    double cross(Offset o, Offset a, Offset b) =>
        (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);

    final lower = <Offset>[];
    for (final p in pts) {
      while (lower.length >= 2 && cross(lower[lower.length - 2], lower.last, p) <= 0) {
        lower.removeLast();
      }
      lower.add(p);
    }

    final upper = <Offset>[];
    for (final p in pts.reversed) {
      while (upper.length >= 2 && cross(upper[upper.length - 2], upper.last, p) <= 0) {
        upper.removeLast();
      }
      upper.add(p);
    }

    lower.removeLast();
    upper.removeLast();
    return [...lower, ...upper];
  }

  static double _polygonArea(List<Offset> pts) {
    double sum = 0;
    for (var i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      sum += a.dx * b.dy - b.dx * a.dy;
    }
    return sum.abs() * 0.5;
  }
}
