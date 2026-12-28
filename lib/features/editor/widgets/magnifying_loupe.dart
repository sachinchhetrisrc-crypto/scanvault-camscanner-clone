import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Precision magnifying loupe shown while dragging a document crop corner handle.
class MagnifyingLoupe extends StatelessWidget {
  const MagnifyingLoupe({
    super.key,
    required this.image,
    required this.normalizedPoint,
    this.loupeSize = 112,
    this.zoom = 2.6,
  });

  final ui.Image image;
  final Offset normalizedPoint;
  final double loupeSize;
  final double zoom;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: loupeSize,
      height: loupeSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.tealAccent, width: 3),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipOval(
        child: CustomPaint(
          painter: _LoupePainter(
            image: image,
            normalizedPoint: normalizedPoint,
            zoom: zoom,
          ),
        ),
      ),
    );
  }
}

class _LoupePainter extends CustomPainter {
  const _LoupePainter({
    required this.image,
    required this.normalizedPoint,
    required this.zoom,
  });

  final ui.Image image;
  final Offset normalizedPoint;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(Colors.black, BlendMode.src);

    final srcSize = (image.width < image.height ? image.width : image.height) /
        (zoom * 2.2);
    final cx = normalizedPoint.dx.clamp(0.0, 1.0) * image.width;
    final cy = normalizedPoint.dy.clamp(0.0, 1.0) * image.height;

    final srcRect = Rect.fromCenter(
      center: Offset(cx, cy),
      width: srcSize,
      height: srcSize,
    );
    final dstRect = Offset.zero & size;

    canvas.drawImageRect(
      image,
      srcRect,
      dstRect,
      Paint()..filterQuality = FilterQuality.medium,
    );

    // Precision crosshair
    final crossPaint = Paint()
      ..color = Colors.tealAccent.withValues(alpha: 0.9)
      ..strokeWidth = 1.4;
    final mid = size.center(Offset.zero);
    canvas.drawLine(Offset(mid.dx - 14, mid.dy), Offset(mid.dx + 14, mid.dy), crossPaint);
    canvas.drawLine(Offset(mid.dx, mid.dy - 14), Offset(mid.dx, mid.dy + 14), crossPaint);
    canvas.drawCircle(mid, 3, Paint()..color = Colors.tealAccent);
  }

  @override
  bool shouldRepaint(covariant _LoupePainter oldDelegate) =>
      oldDelegate.normalizedPoint != normalizedPoint || oldDelegate.image != image;
}
