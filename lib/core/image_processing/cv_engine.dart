import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:image/image.dart' as img;

/// Pure-Dart classic computer vision engine implementing:
/// - Gaussian smoothing
/// - Canny edge detection (Sobel + NMS + double-threshold hysteresis)
/// - Morphological dilation
/// - Connected-component boundary extraction
/// - Convex hull + Douglas-Peucker 4-corner quadrilateral approximation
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

  /// Detects the most likely 4-corner document boundary, returning normalized
  /// clockwise corners: [topLeft, topRight, bottomRight, bottomLeft].
  static List<Offset> detectDocumentCorners(img.Image source) {
    const maxDim = 280;
    final scale = math.min(1.0, maxDim / math.max(source.width, source.height));
    final w = math.max(16, (source.width * scale).round());
    final h = math.max(16, (source.height * scale).round());
    final small = scale < 1.0
        ? img.copyResize(source, width: w, height: h, interpolation: img.Interpolation.average)
        : source;

    // 1. Grayscale conversion
    final gray = List<double>.filled(w * h, 0);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = small.getPixel(x, y);
        gray[y * w + x] = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
      }
    }

    return _detectFromGray(gray, w, h) ?? defaultCorners;
  }

  /// Fast live-preview document detection directly from a camera Y-plane (or
  /// single-channel luma buffer). Returns null when no strong document quad is
  /// present, allowing live overlays and corner-stability auto-shutter to skip
  /// false positives.
  static List<Offset>? detectDocumentCornersFromLuma(
    Uint8List luma,
    int width,
    int height, {
    int rowStride = 0,
    int pixelStride = 1,
    int maxDim = 180,
    int rotateQuarterTurns = 0,
  }) {
    if (width < 16 || height < 16 || luma.isEmpty) return null;
    final stride = rowStride <= 0 ? width * pixelStride : rowStride;
    final scale = math.min(1.0, maxDim / math.max(width, height));
    final sw = math.max(16, (width * scale).round());
    final sh = math.max(16, (height * scale).round());

    final sampled = List<double>.filled(sw * sh, 0);
    for (var y = 0; y < sh; y++) {
      final sy = ((y / sh) * height).floor().clamp(0, height - 1);
      final rowOff = sy * stride;
      for (var x = 0; x < sw; x++) {
        final sx = ((x / sw) * width).floor().clamp(0, width - 1);
        final idx = rowOff + sx * pixelStride;
        sampled[y * sw + x] = idx < luma.length ? luma[idx].toDouble() : 0.0;
      }
    }

    final corners = _detectFromGray(sampled, sw, sh);
    if (corners == null) return null;

    final q = ((rotateQuarterTurns % 4) + 4) % 4;
    if (q == 0) return corners;
    final rotated = corners.map((c) {
      return switch (q) {
        1 => Offset(1.0 - c.dy, c.dx),
        2 => Offset(1.0 - c.dx, 1.0 - c.dy),
        3 => Offset(c.dy, 1.0 - c.dx),
        _ => c,
      };
    }).toList();
    return orderCorners(rotated);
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

  /// Classic horizontal projection-profile skew estimator (zero AI).
  /// Returns the rotation correction in degrees (-12.0 .. +12.0) that maximizes
  /// row-density variance across dark ink pixels (aligning text lines horizontally).
  static double estimateSkewAngle(img.Image source) {
    const maxDim = 220;
    final scale = math.min(1.0, maxDim / math.max(source.width, source.height));
    final w = math.max(24, (source.width * scale).round());
    final h = math.max(24, (source.height * scale).round());
    final small = scale < 1.0
        ? img.copyResize(source, width: w, height: h, interpolation: img.Interpolation.average)
        : source;

    // Collect dark ink points relative to center using mean-offset threshold
    final lums = List<double>.filled(w * h, 0);
    double sumLum = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = small.getPixel(x, y);
        final lum = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
        lums[y * w + x] = lum;
        sumLum += lum;
      }
    }
    final threshold = (sumLum / (w * h)) * 0.78;
    final cx = w * 0.5;
    final cy = h * 0.5;
    final inkX = <double>[];
    final inkY = <double>[];
    for (var y = (h * 0.05).round(); y < (h * 0.95).round(); y++) {
      for (var x = (w * 0.05).round(); x < (w * 0.95).round(); x++) {
        if (lums[y * w + x] < threshold) {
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

    // Coarse search: -12°..+12° in 1° steps
    for (var deg = -12.0; deg <= 12.0; deg += 1.0) {
      final sc = scoreAngle(deg);
      if (sc > bestScore) {
        bestScore = sc;
        bestAngle = deg;
      }
    }
    // Fine search: ±1.0° in 0.25° steps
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

  /// Multi-strategy classic CV document detector:
  /// 1. Canny edge detection + morphological dilation (scores top components)
  /// 2. Otsu bright-paper segmentation (handles soft shadows & textured desks)
  /// 3. Border-median contrast segmentation (handles colored/dark cards)
  ///
  /// Scores every valid convex quadrilateral candidate by area, corner-angle
  /// orthogonality, and rectangularity, returning the best normalized quad.
  static List<Offset>? _detectFromGray(List<double> gray, int w, int h) {
    final blurred = _gaussianBlur5x5(gray, w, h);
    final candidates = <({List<Offset> quad, double score})>[];

    void addCandidate(List<Offset>? rawQuad, {double bonus = 1.0}) {
      if (rawQuad == null || rawQuad.length != 4) return;
      final ordered = orderCorners(
        rawQuad
            .map(
              (pt) => Offset(
                (pt.dx / w).clamp(0.0, 1.0),
                (pt.dy / h).clamp(0.0, 1.0),
              ),
            )
            .toList(),
      );
      final score = _scoreQuad(ordered) * bonus;
      if (score > 0.0) {
        candidates.add((quad: ordered, score: score));
      }
    }

    // Strategy 1: Canny edge detection + 2x dilation to fuse dashed borders
    final edges = _cannyEdgeDetect(blurred, w, h);
    final dilated = _dilate3x3(_dilate3x3(edges, w, h), w, h);
    final edgeComponents = _topEdgeComponents(dilated, w, h, maxCount: 4);
    for (final comp in edgeComponents) {
      final hull = _convexHull(comp);
      if (hull.length >= 4) {
        addCandidate(_approximateQuad(hull, w, h), bonus: 1.08);
      }
    }

    // Strategy 2: Otsu threshold bright-paper segmentation
    final otsuT = _computeOtsuThreshold(blurred);
    final brightMask = List<bool>.generate(
      w * h,
      (i) => blurred[i] >= otsuT,
    );
    final brightComp = _largestRegionBoundary(brightMask, w, h);
    if (brightComp.length >= 40) {
      final hull = _convexHull(brightComp);
      if (hull.length >= 4) {
        addCandidate(_approximateQuad(hull, w, h), bonus: 1.12);
      }
    }

    // Strategy 3: Border-median contrast segmentation (dark/colored doc on light desk or vice versa)
    final borderSamples = <double>[];
    for (var x = 0; x < w; x += 2) {
      borderSamples.add(blurred[x]);
      borderSamples.add(blurred[(h - 1) * w + x]);
    }
    for (var y = 0; y < h; y += 2) {
      borderSamples.add(blurred[y * w]);
      borderSamples.add(blurred[y * w + (w - 1)]);
    }
    borderSamples.sort();
    final borderMed = borderSamples[borderSamples.length ~/ 2];
    final contrastMask = List<bool>.generate(
      w * h,
      (i) => (blurred[i] - borderMed).abs() > 28.0,
    );
    final contrastComp = _largestRegionBoundary(contrastMask, w, h);
    if (contrastComp.length >= 40) {
      final hull = _convexHull(contrastComp);
      if (hull.length >= 4) {
        addCandidate(_approximateQuad(hull, w, h), bonus: 1.05);
      }
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.score.compareTo(a.score));
    return candidates.first.quad;
  }

  static double _scoreQuad(List<Offset> quad) {
    if (quad.length != 4) return 0.0;
    final area = _polygonArea(quad);
    if (area < 0.12 || area > 0.96) return 0.0;

    // Verify convexity (all cross products share sign) and sensible corner angles
    double? sign;
    double anglePenalty = 1.0;
    for (var i = 0; i < 4; i++) {
      final prev = quad[(i + 3) % 4];
      final curr = quad[i];
      final next = quad[(i + 1) % 4];
      final v1 = prev - curr;
      final v2 = next - curr;
      final len1 = v1.distance;
      final len2 = v2.distance;
      if (len1 < 0.12 || len2 < 0.12) return 0.0;

      final cross = v1.dx * v2.dy - v1.dy * v2.dx;
      if (cross.abs() < 1e-5) return 0.0;
      if (sign == null) {
        sign = cross.sign;
      } else if (cross.sign != sign) {
        return 0.0; // Non-convex
      }

      final cosAngle = ((v1.dx * v2.dx + v1.dy * v2.dy) / (len1 * len2))
          .clamp(-1.0, 1.0);
      final deg = math.acos(cosAngle) * 180.0 / math.pi;
      if (deg < 48.0 || deg > 132.0) return 0.0;
      // Favor near-90° corners softly (perspective-friendly)
      final dev = (deg - 90.0).abs();
      anglePenalty *= (1.0 - dev / 180.0);
    }

    // Bounding-box rectangularity check
    double minX = 1, maxX = 0, minY = 1, maxY = 0;
    for (final p in quad) {
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    final boxArea = math.max(1e-4, (maxX - minX) * (maxY - minY));
    final rectangularity = (area / boxArea).clamp(0.0, 1.0);
    if (rectangularity < 0.48) return 0.0;

    return area * rectangularity * (0.4 + 0.6 * anglePenalty);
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
    int maxCount = 4,
  }) {
    final visited = List<bool>.filled(w * h, false);
    final scored = <({List<Offset> pts, double score})>[];

    for (var y = 2; y < h - 2; y++) {
      for (var x = 2; x < w - 2; x++) {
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
        if (pts.length >= 45 && boxArea > w * h * 0.1) {
          scored.add((pts: pts, score: boxArea));
        }
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(maxCount).map((e) => e.pts).toList();
  }

  /// Finds the largest connected foreground region (avoiding frames touching
  /// all 4 image edges) and returns its boundary pixels for convex hull fitting.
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
        var touchesEdges = 0;
        bool touchTop = false, touchBot = false, touchLeft = false, touchRight = false;

        while (queue.isNotEmpty) {
          final idx = queue.removeLast();
          final cx = idx % w;
          final cy = idx ~/ w;
          area++;

          if (cy <= 1) touchTop = true;
          if (cy >= h - 2) touchBot = true;
          if (cx <= 1) touchLeft = true;
          if (cx >= w - 2) touchRight = true;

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

        if (touchTop) touchesEdges++;
        if (touchBot) touchesEdges++;
        if (touchLeft) touchesEdges++;
        if (touchRight) touchesEdges++;

        if (area > bestArea &&
            area >= (w * h * 0.12) &&
            area <= (w * h * 0.94) &&
            touchesEdges < 4) {
          bestArea = area;
          bestBoundary = boundary;
        }
      }
    }
    return bestBoundary;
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
    final blurred = _gaussianBlur5x5(gray, w, h);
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

  /// Orders 4 arbitrary points clockwise: [TL, TR, BR, BL].
  static List<Offset> orderCorners(List<Offset> pts) {
    if (pts.length != 4) return defaultCorners;
    final sorted = List<Offset>.from(pts);
    // TL has smallest x+y, BR has largest x+y
    sorted.sort((a, b) => (a.dx + a.dy).compareTo(b.dx + b.dy));
    final tl = sorted.first;
    final br = sorted.last;
    final remaining = [sorted[1], sorted[2]];
    // TR has larger x-y than BL
    remaining.sort((a, b) => (a.dy - a.dx).compareTo(b.dy - b.dx));
    final tr = remaining.first;
    final bl = remaining.last;
    return [tl, tr, br, bl];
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

    // Fast path when corners are practically the full frame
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
        .map((c) => Offset(c.dx.clamp(0.0, 1.0) * (sw - 1), c.dy.clamp(0.0, 1.0) * (sh - 1)))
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

    // Inverse homography: maps destination pixel (x, y) -> source pixel (u, v)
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

        final r = (p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11).round().clamp(0, 255);
        final g = (p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11).round().clamp(0, 255);
        final b = (p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11).round().clamp(0, 255);

        out.setPixelRgb(x, y, r, g, b);
      }
    }

    return out;
  }

  /// Solves the 3x3 projective homography matrix H such that H * src[i] ~ dst[i].
  /// Returns row-major 9-element list with H[8] = 1.0, or null if singular.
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

    // Gaussian elimination with partial pivoting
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

    // Horizontal pass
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

    // Vertical pass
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
    final mag = List<double>.filled(w * h, 0);
    final dir = List<int>.filled(w * h, 0);
    double maxMag = 0;

    // Sobel gradients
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

        final gx = -tl + tr - 2 * ml + 2 * mr - bl + br;
        final gy = -tl - 2 * tc - tr + bl + 2 * bc + br;
        final m = math.sqrt(gx * gx + gy * gy);
        final idx = y * w + x;
        mag[idx] = m;
        if (m > maxMag) maxMag = m;

        var angle = math.atan2(gy, gx) * 180 / math.pi;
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

    // Non-maximum suppression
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
          if (m > 12) nonZero.add(m);
        }
      }
    }

    if (nonZero.isEmpty || maxMag < 1e-3) return List<bool>.filled(w * h, false);
    nonZero.sort();
    final median = nonZero[(nonZero.length * 0.72).floor().clamp(0, nonZero.length - 1)];
    final high = math.max(30.0, median);
    final low = high * 0.42;

    // Hysteresis edge tracking
    final state = List<int>.filled(w * h, 0); // 0=none, 1=weak, 2=strong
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

  /// Andrew's monotone chain convex hull.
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

  /// Attempts to reduce convex hull to a 4-corner quadrilateral via
  /// iterative epsilon tuning, falling back to extremal quadrant points.
  static List<Offset>? _approximateQuad(List<Offset> hull, int w, int h) {
    if (hull.length == 4) return hull;

    // Extremal corner fallback inside the convex hull (TL, TR, BR, BL)
    Offset tl = hull.first, tr = hull.first, br = hull.first, bl = hull.first;
    for (final p in hull) {
      if (p.dx + p.dy < tl.dx + tl.dy) tl = p;
      if (p.dx + p.dy > br.dx + br.dy) br = p;
      if (p.dx - p.dy > tr.dx - tr.dy) tr = p;
      if (p.dx - p.dy < bl.dx - bl.dy) bl = p;
    }

    final perimeter = _polygonPerimeter(hull);
    for (var frac = 0.02; frac <= 0.14; frac += 0.015) {
      final approx = _douglasPeuckerClosed(hull, perimeter * frac);
      if (approx.length == 4) {
        return approx;
      }
    }

    final extremal = [tl, tr, br, bl];
    if (_polygonArea(extremal) < (w * h * 0.1)) return null;
    return extremal;
  }

  static List<Offset> _douglasPeuckerClosed(List<Offset> pts, double eps) {
    if (pts.length <= 4) return pts;
    // Split closed polygon at the two farthest points from index 0
    var maxDist = 0.0;
    var splitIdx = 1;
    for (var i = 1; i < pts.length; i++) {
      final d = (pts[i] - pts[0]).distance;
      if (d > maxDist) {
        maxDist = d;
        splitIdx = i;
      }
    }
    final firstHalf = _dpOpen(pts.sublist(0, splitIdx + 1), eps);
    final secondHalf = _dpOpen([...pts.sublist(splitIdx), pts.first], eps);
    return [
      ...firstHalf.sublist(0, firstHalf.length - 1),
      ...secondHalf.sublist(0, secondHalf.length - 1),
    ];
  }

  static List<Offset> _dpOpen(List<Offset> pts, double eps) {
    if (pts.length <= 2) return pts;
    var maxD = 0.0;
    var index = 0;
    final start = pts.first;
    final end = pts.last;
    for (var i = 1; i < pts.length - 1; i++) {
      final d = _perpDistance(pts[i], start, end);
      if (d > maxD) {
        maxD = d;
        index = i;
      }
    }
    if (maxD > eps) {
      final left = _dpOpen(pts.sublist(0, index + 1), eps);
      final right = _dpOpen(pts.sublist(index), eps);
      return [...left.sublist(0, left.length - 1), ...right];
    }
    return [start, end];
  }

  static double _perpDistance(Offset p, Offset a, Offset b) {
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1e-6) return (p - a).distance;
    return ((dy * p.dx - dx * p.dy + b.dx * a.dy - b.dy * a.dx).abs()) / len;
  }

  static double _polygonPerimeter(List<Offset> pts) {
    double p = 0;
    for (var i = 0; i < pts.length; i++) {
      p += (pts[(i + 1) % pts.length] - pts[i]).distance;
    }
    return p;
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
