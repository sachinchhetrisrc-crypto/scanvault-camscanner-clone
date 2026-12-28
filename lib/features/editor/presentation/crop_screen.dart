import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/image_processing/cv_engine.dart';
import '../../../core/image_processing/image_filters.dart';
import '../widgets/magnifying_loupe.dart';

class CropScreen extends StatefulWidget {
  const CropScreen({
    super.key,
    required this.originalPath,
    required this.initialCorners,
  });

  final String originalPath;
  final List<Offset> initialCorners;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  ui.Image? _decodedImage;
  late List<Offset> _corners;
  int? _activeHandle;
  bool _detecting = false;

  @override
  void initState() {
    super.initState();
    _corners = widget.initialCorners.length == 4
        ? List<Offset>.from(widget.initialCorners)
        : List<Offset>.from(CvEngine.defaultCorners);
    _loadImage();
  }

  Future<void> _loadImage() async {
    final file = File(widget.originalPath);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    if (mounted) {
      setState(() => _decodedImage = frame.image);
    }
  }

  Future<void> _autoDetect() async {
    setState(() => _detecting = true);
    try {
      final bytes = await File(widget.originalPath).readAsBytes();
      final detected = await ImageFilters.detectCornersInIsolate(bytes);
      if (mounted) {
        setState(() => _corners = List<Offset>.from(detected));
      }
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  Rect _computeImageRect(Size boxSize, ui.Image image) {
    final imgAspect = image.width / image.height;
    final boxAspect = boxSize.width / boxSize.height;
    double w, h;
    if (imgAspect > boxAspect) {
      w = boxSize.width;
      h = w / imgAspect;
    } else {
      h = boxSize.height;
      w = h * imgAspect;
    }
    return Rect.fromCenter(
      center: Offset(boxSize.width / 2, boxSize.height / 2),
      width: w,
      height: h,
    );
  }

  void _onPanStart(DragStartDetails details, Rect imgRect) {
    var bestIdx = -1;
    var bestDist = 48.0;
    for (var i = 0; i < 4; i++) {
      final pt = Offset(
        imgRect.left + _corners[i].dx * imgRect.width,
        imgRect.top + _corners[i].dy * imgRect.height,
      );
      final d = (pt - details.localPosition).distance;
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    if (bestIdx != -1) {
      setState(() => _activeHandle = bestIdx);
    }
  }

  void _onPanUpdate(DragUpdateDetails details, Rect imgRect) {
    final idx = _activeHandle;
    if (idx == null) return;
    final nx = ((details.localPosition.dx - imgRect.left) / imgRect.width)
        .clamp(0.0, 1.0);
    final ny = ((details.localPosition.dy - imgRect.top) / imgRect.height)
        .clamp(0.0, 1.0);
    setState(() {
      _corners[idx] = Offset(nx, ny);
    });
  }

  void _onPanEnd(DragEndDetails _) {
    setState(() => _activeHandle = null);
  }

  @override
  Widget build(BuildContext context) {
    final img = _decodedImage;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Crop & Perspective'),
        actions: [
          TextButton.icon(
            onPressed: () {
              final ordered = CvEngine.orderCorners(_corners);
              Navigator.of(context).pop<List<Offset>>(ordered);
            },
            icon: const Icon(Icons.check_rounded, color: Colors.tealAccent),
            label: const Text(
              'Apply',
              style: TextStyle(color: Colors.tealAccent, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      body: img == null
          ? const Center(child: CircularProgressIndicator(color: Colors.tealAccent))
          : Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
                        final imgRect = _computeImageRect(boxSize, img);
                        return GestureDetector(
                          onPanStart: (d) => _onPanStart(d, imgRect),
                          onPanUpdate: (d) => _onPanUpdate(d, imgRect),
                          onPanEnd: _onPanEnd,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              CustomPaint(
                                size: boxSize,
                                painter: _CropOverlayPainter(
                                  image: img,
                                  imgRect: imgRect,
                                  corners: _corners,
                                  activeHandle: _activeHandle,
                                ),
                              ),
                              if (_activeHandle != null)
                                Positioned(
                                  left: (imgRect.left +
                                          _corners[_activeHandle!].dx * imgRect.width -
                                          56)
                                      .clamp(0.0, boxSize.width - 112),
                                  top: (imgRect.top +
                                          _corners[_activeHandle!].dy * imgRect.height -
                                          142)
                                      .clamp(0.0, boxSize.height - 112),
                                  child: IgnorePointer(
                                    child: MagnifyingLoupe(
                                      image: img,
                                      normalizedPoint: _corners[_activeHandle!],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Container(
                  color: const Color(0xFF14181D),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      TextButton.icon(
                        onPressed: _detecting ? null : _autoDetect,
                        icon: _detecting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.tealAccent,
                                ),
                              )
                            : const Icon(Icons.auto_fix_high_rounded,
                                color: Colors.tealAccent),
                        label: const Text(
                          'Auto Detect',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(
                          () => _corners = List<Offset>.from(CvEngine.fullCorners),
                        ),
                        icon: const Icon(Icons.crop_free_rounded, color: Colors.white70),
                        label: const Text(
                          'Full Page',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(
                          () => _corners = List<Offset>.from(widget.initialCorners),
                        ),
                        icon: const Icon(Icons.undo_rounded, color: Colors.white70),
                        label: const Text(
                          'Reset',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({
    required this.image,
    required this.imgRect,
    required this.corners,
    required this.activeHandle,
  });

  final ui.Image image;
  final Rect imgRect;
  final List<Offset> corners;
  final int? activeHandle;

  @override
  void paint(Canvas canvas, Size size) {
    // Draw image
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      imgRect,
      Paint()..filterQuality = FilterQuality.medium,
    );

    final pts = corners
        .map((c) => Offset(
              imgRect.left + c.dx * imgRect.width,
              imgRect.top + c.dy * imgRect.height,
            ))
        .toList();

    final quadPath = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    // Dim outside area
    final outer = Path()
      ..addRect(imgRect)
      ..addPath(quadPath, Offset.zero)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outer, Paint()..color = Colors.black.withValues(alpha: 0.48));

    // Quad outline
    canvas.drawPath(
      quadPath,
      Paint()
        ..color = Colors.tealAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    // Midpoint edge ticks
    final handleFill = Paint()..color = Colors.tealAccent;
    final handleBorder = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;

    for (var i = 0; i < 4; i++) {
      final isActive = i == activeHandle;
      final r = isActive ? 14.0 : 11.0;
      canvas.drawCircle(pts[i], r, handleFill);
      canvas.drawCircle(pts[i], r, handleBorder);
    }
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) => true;
}
