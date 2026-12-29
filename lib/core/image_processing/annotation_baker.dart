import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;

import '../models/annotation_item.dart';
import '../models/scan_page.dart';
import '../models/watermark_config.dart';
import 'image_filters.dart';

/// Renders the complete processed page including classic filters, crop/warp,
/// mosaic redactions, freehand pen/highlighter, text boxes, signatures, and
/// watermarks into a crisp JPEG byte buffer.
class AnnotationBaker {
  AnnotationBaker._();

  /// Renders ONLY the base transformed & filtered page (crop, rotate, deskew,
  /// filter, manual sliders) without annotations or watermarks so markup
  /// editing stays 100% non-destructive.
  static Future<ImageProcessResult> renderBasePage(
    ScanPage page, {
    int maxDimension = 2000,
    int jpegQuality = 88,
  }) async {
    final origFile = File(page.originalPath);
    if (!await origFile.exists()) {
      final fallback = File(page.processedPath);
      if (await fallback.exists()) {
        final b = await fallback.readAsBytes();
        return ImageProcessResult(
          bytes: b,
          width: page.width,
          height: page.height,
        );
      }
      return ImageProcessResult(bytes: Uint8List(0), width: 0, height: 0);
    }

    final srcBytes = await origFile.readAsBytes();
    return ImageFilters.processInIsolate(
      ImageProcessRequest(
        sourceBytes: srcBytes,
        filter: page.filter,
        brightness: page.brightness,
        contrast: page.contrast,
        sharpness: page.sharpness,
        rotationQuarter: page.rotationQuarter,
        deskewDegrees: page.deskewDegrees,
        cropCorners: page.cropCorners,
        maxDimension: maxDimension,
        jpegQuality: jpegQuality,
      ),
    );
  }

  /// Renders the unfiltered original cropped/oriented page for Before/After comparison.
  static Future<ImageProcessResult> renderOriginalComparison(
    ScanPage page, {
    int maxDimension = 1200,
    int jpegQuality = 82,
  }) async {
    final origFile = File(page.originalPath);
    if (!await origFile.exists()) {
      return ImageProcessResult(bytes: Uint8List(0), width: 0, height: 0);
    }
    final srcBytes = await origFile.readAsBytes();
    return ImageFilters.processInIsolate(
      ImageProcessRequest(
        sourceBytes: srcBytes,
        filter: DocumentFilter.original,
        rotationQuarter: page.rotationQuarter,
        deskewDegrees: page.deskewDegrees,
        cropCorners: page.cropCorners,
        maxDimension: maxDimension,
        jpegQuality: jpegQuality,
      ),
    );
  }

  static Future<ImageProcessResult> renderFullPage(
    ScanPage page, {
    int maxDimension = 2000,
    int jpegQuality = 88,
  }) async {
    final baseResult = await renderBasePage(
      page,
      maxDimension: maxDimension,
      jpegQuality: jpegQuality,
    );

    if (baseResult.bytes.isEmpty ||
        (page.annotations.isEmpty && !page.watermark.enabled)) {
      return baseResult;
    }

    // Apply pixel-level mosaic/blur redactions first
    Uint8List workingBytes = baseResult.bytes;
    final mosaicItems =
        page.annotations.where((a) => a.type == AnnotationType.mosaic).toList();
    if (mosaicItems.isNotEmpty) {
      final decoded = img.decodeImage(workingBytes);
      if (decoded != null) {
        _applyMosaicRedactions(decoded, mosaicItems);
        workingBytes = Uint8List.fromList(img.encodeJpg(decoded, quality: 95));
      }
    }

    // Composite vector annotations, solid redactions, signatures, and watermark via ui.Canvas
    final codec = await ui.instantiateImageCodec(workingBytes);
    final frame = await codec.getNextFrame();
    final baseImage = frame.image;
    final w = baseImage.width.toDouble();
    final h = baseImage.height.toDouble();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w, h));
    canvas.drawImage(baseImage, Offset.zero, Paint());

    // Preload any signature images
    final sigImages = <String, ui.Image>{};
    for (final item in page.annotations) {
      if (item.type == AnnotationType.signature &&
          item.signaturePath != null &&
          !sigImages.containsKey(item.signaturePath)) {
        final sigFile = File(item.signaturePath!);
        if (await sigFile.exists()) {
          final sigBytes = await sigFile.readAsBytes();
          final sigCodec = await ui.instantiateImageCodec(sigBytes);
          final sigFrame = await sigCodec.getNextFrame();
          sigImages[item.signaturePath!] = sigFrame.image;
        }
      }
    }

    // Draw freehand strokes, highlighters, solid redactions, text, and signatures
    for (final item in page.annotations) {
      switch (item.type) {
        case AnnotationType.mosaic:
          continue; // Already baked at pixel level
        case AnnotationType.solidRedact:
          _drawSolidRedact(canvas, item, w, h);
        case AnnotationType.pen:
        case AnnotationType.highlighter:
          _drawStroke(canvas, item, w, h);
        case AnnotationType.text:
          _drawTextItem(canvas, item, w, h);
        case AnnotationType.stamp:
          _drawStampItem(canvas, item, w, h);
        case AnnotationType.signature:
          final sigImg = sigImages[item.signaturePath];
          if (sigImg != null) {
            _drawSignatureItem(canvas, item, sigImg, w, h);
          }
      }
    }

    // Draw watermark
    if (page.watermark.enabled && page.watermark.text.trim().isNotEmpty) {
      drawWatermark(canvas, Size(w, h), page.watermark);
    }

    final picture = recorder.endRecording();
    final rendered = await picture.toImage(w.round(), h.round());
    final rgbaData =
        await rendered.toByteData(format: ui.ImageByteFormat.rawRgba);

    if (rgbaData == null) {
      return ImageProcessResult(
        bytes: workingBytes,
        width: w.round(),
        height: h.round(),
      );
    }

    final outImg = img.Image.fromBytes(
      width: rendered.width,
      height: rendered.height,
      bytes: rgbaData.buffer,
      numChannels: 4,
      order: img.ChannelOrder.rgba,
    );
    final jpeg = Uint8List.fromList(img.encodeJpg(outImg, quality: jpegQuality));
    return ImageProcessResult(
      bytes: jpeg,
      width: rendered.width,
      height: rendered.height,
    );
  }

  static void _drawStampItem(
    Canvas canvas,
    AnnotationItem item,
    double w,
    double h,
  ) {
    final text = (item.text ?? '').trim();
    if (text.isEmpty) return;
    final minDim = math.min(w, h);
    final fontSize = item.fontSize * minDim;
    final color = Color(item.colorValue).withValues(alpha: item.opacity);

    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
          letterSpacing: fontSize * 0.12,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w * 0.85);

    final padH = fontSize * 0.55;
    final padV = fontSize * 0.28;
    final boxRect = Rect.fromCenter(
      center: Offset.zero,
      width: tp.width + padH * 2,
      height: tp.height + padV * 2,
    );
    final rrect = RRect.fromRectAndRadius(boxRect, Radius.circular(fontSize * 0.18));

    canvas.save();
    canvas.translate(item.position.dx * w, item.position.dy * h);
    canvas.rotate(item.rotation);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.0, fontSize * 0.11),
    );
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  static void _drawSolidRedact(
    Canvas canvas,
    AnnotationItem item,
    double w,
    double h,
  ) {
    if (item.points.length < 2) return;
    final p1 = Offset(item.points.first.dx * w, item.points.first.dy * h);
    final p2 = Offset(item.points.last.dx * w, item.points.last.dy * h);
    canvas.drawRect(
      Rect.fromPoints(p1, p2),
      Paint()
        ..color = Color(item.colorValue).withValues(alpha: 1.0)
        ..style = PaintingStyle.fill,
    );
  }

  static void _applyMosaicRedactions(
    img.Image image,
    List<AnnotationItem> mosaics,
  ) {
    final w = image.width;
    final h = image.height;
    final minDim = math.min(w, h);
    final blockSize = math.max(10, (minDim * 0.022).round());
    final processedBlocks = <int>{};

    for (final item in mosaics) {
      final radius = math.max(blockSize, (item.strokeWidth * minDim * 1.4).round());
      for (final pt in item.points) {
        final cx = (pt.dx * w).round();
        final cy = (pt.dy * h).round();
        final x0 = math.max(0, cx - radius);
        final y0 = math.max(0, cy - radius);
        final x1 = math.min(w - 1, cx + radius);
        final y1 = math.min(h - 1, cy + radius);

        final bxStart = (x0 ~/ blockSize) * blockSize;
        final byStart = (y0 ~/ blockSize) * blockSize;
        for (var by = byStart; by <= y1; by += blockSize) {
          for (var bx = bxStart; bx <= x1; bx += blockSize) {
            final key = by * 100000 + bx;
            if (!processedBlocks.add(key)) continue;

            final endX = math.min(w, bx + blockSize);
            final endY = math.min(h, by + blockSize);
            int sumR = 0, sumG = 0, sumB = 0, count = 0;
            for (var py = by; py < endY; py++) {
              for (var px = bx; px < endX; px++) {
                final c = image.getPixel(px, py);
                sumR += c.r.toInt();
                sumG += c.g.toInt();
                sumB += c.b.toInt();
                count++;
              }
            }
            if (count == 0) continue;
            final avgR = (sumR / count).round();
            final avgG = (sumG / count).round();
            final avgB = (sumB / count).round();
            for (var py = by; py < endY; py++) {
              for (var px = bx; px < endX; px++) {
                image.setPixelRgb(px, py, avgR, avgG, avgB);
              }
            }
          }
        }
      }
    }
  }

  static void _drawStroke(
    Canvas canvas,
    AnnotationItem item,
    double w,
    double h,
  ) {
    if (item.points.length < 2) return;
    final path = Path()
      ..moveTo(item.points.first.dx * w, item.points.first.dy * h);
    for (var i = 1; i < item.points.length; i++) {
      path.lineTo(item.points[i].dx * w, item.points[i].dy * h);
    }
    final paint = Paint()
      ..color = Color(item.colorValue).withValues(alpha: item.opacity)
      ..strokeWidth = item.strokeWidth * math.min(w, h)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (item.type == AnnotationType.highlighter) {
      paint.blendMode = BlendMode.multiply;
    }
    canvas.drawPath(path, paint);
  }

  static void _drawTextItem(
    Canvas canvas,
    AnnotationItem item,
    double w,
    double h,
  ) {
    final text = item.text ?? '';
    if (text.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: Color(item.colorValue).withValues(alpha: item.opacity),
          fontSize: item.fontSize * math.min(w, h),
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w * 0.9);

    canvas.save();
    canvas.translate(item.position.dx * w, item.position.dy * h);
    canvas.rotate(item.rotation);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  static void _drawSignatureItem(
    Canvas canvas,
    AnnotationItem item,
    ui.Image sigImg,
    double w,
    double h,
  ) {
    final targetW = item.scale * w;
    final aspect = sigImg.width / math.max(1, sigImg.height);
    final targetH = targetW / aspect;

    canvas.save();
    canvas.translate(item.position.dx * w, item.position.dy * h);
    canvas.rotate(item.rotation);
    canvas.drawImageRect(
      sigImg,
      Rect.fromLTWH(0, 0, sigImg.width.toDouble(), sigImg.height.toDouble()),
      Rect.fromCenter(center: Offset.zero, width: targetW, height: targetH),
      Paint()..filterQuality = FilterQuality.high,
    );
    canvas.restore();
  }

  /// Shared watermark renderer used both in live preview overlay and baked output.
  static void drawWatermark(
    Canvas canvas,
    Size size,
    WatermarkConfig config,
  ) {
    if (!config.enabled || config.text.trim().isEmpty) return;
    final scaledFontSize =
        (config.fontSize / 400.0) * math.min(size.width, size.height);
    final tp = TextPainter(
      text: TextSpan(
        text: config.text,
        style: TextStyle(
          color: Color(config.colorValue).withValues(
            alpha: config.opacity.clamp(0.05, 1.0),
          ),
          fontSize: scaledFontSize.clamp(8.0, 180.0),
          fontWeight: FontWeight.w800,
          letterSpacing: 1.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final rad = config.rotationDeg * math.pi / 180.0;

    if (!config.tiled) {
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2);
      canvas.rotate(rad);
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
      return;
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final stepX = math.max(tp.width * 1.45, size.width * 0.35);
    final stepY = math.max(tp.height * 3.0, size.height * 0.22);
    for (double y = -size.height * 0.5; y < size.height * 1.5; y += stepY) {
      for (double x = -size.width * 0.5; x < size.width * 1.5; x += stepX) {
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(rad);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        canvas.restore();
      }
    }
    canvas.restore();
  }
}
