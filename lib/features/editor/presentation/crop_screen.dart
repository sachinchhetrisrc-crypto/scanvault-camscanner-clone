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
    this.autoDetectedFound,
    this.isCaptureConfirm = false,
  });

  final String originalPath;
  final List<Offset> initialCorners;
  final bool? autoDetectedFound;
  final bool isCaptureConfirm;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  ui.Image? _decodedImage;
  late List<Offset> _corners;

  /// 0..3 = corner handles (TL, TR, BR, BL)
  /// 4..7 = edge midpoint handles (Top, Right, Bottom, Left)
  int? _activeHandle;
  Offset? _lastDragNorm;
  bool _detecting = false;
  bool? _edgesFound;

  @override
  void initState() {
    super.initState();
    _corners = widget.initialCorners.length == 4
        ? List<Offset>.from(widget.initialCorners)
        : List<Offset>.from(CvEngine.defaultCorners);
    _edgesFound = widget.autoDetectedFound;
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
      final res = await ImageFilters.detectCornersDetailedInIsolate(bytes);
      if (mounted) {
        setState(() {
          _corners = List<Offset>.from(res.corners);
          _edgesFound = res.found;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              res.found
                  ? 'Paper edges detected — drag corners or edges to fine-tune'
                  : 'No clear paper border found — adjust corners manually',
            ),
          ),
        );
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
    var bestDist = 42.0;

    // Prioritize corner handles first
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

    // Check mid-edge bar handles (move whole edge at once)
    if (bestIdx == -1) {
      bestDist = 36.0;
      for (var i = 0; i < 4; i++) {
        final a = _corners[i];
        final b = _corners[(i + 1) % 4];
        final mid = Offset(
          imgRect.left + ((a.dx + b.dx) * 0.5) * imgRect.width,
          imgRect.top + ((a.dy + b.dy) * 0.5) * imgRect.height,
        );
        final d = (mid - details.localPosition).distance;
        if (d < bestDist) {
          bestDist = d;
          bestIdx = 4 + i;
        }
      }
    }

    if (bestIdx != -1) {
      setState(() {
        _activeHandle = bestIdx;
        _lastDragNorm = Offset(
          ((details.localPosition.dx - imgRect.left) / imgRect.width)
              .clamp(0.0, 1.0),
          ((details.localPosition.dy - imgRect.top) / imgRect.height)
              .clamp(0.0, 1.0),
        );
      });
    }
  }

  void _onPanUpdate(DragUpdateDetails details, Rect imgRect) {
    final idx = _activeHandle;
    if (idx == null) return;
    final nx = ((details.localPosition.dx - imgRect.left) / imgRect.width)
        .clamp(0.0, 1.0);
    final ny = ((details.localPosition.dy - imgRect.top) / imgRect.height)
        .clamp(0.0, 1.0);
    final curr = Offset(nx, ny);

    setState(() {
      if (idx < 4) {
        _corners[idx] = curr;
      } else {
        final prev = _lastDragNorm ?? curr;
        final delta = curr - prev;
        final c1 = idx - 4;
        final c2 = (c1 + 1) % 4;
        _corners[c1] = Offset(
          (_corners[c1].dx + delta.dx).clamp(0.0, 1.0),
          (_corners[c1].dy + delta.dy).clamp(0.0, 1.0),
        );
        _corners[c2] = Offset(
          (_corners[c2].dx + delta.dx).clamp(0.0, 1.0),
          (_corners[c2].dy + delta.dy).clamp(0.0, 1.0),
        );
      }
      _lastDragNorm = curr;
    });
  }

  void _onPanEnd(DragEndDetails _) {
    setState(() {
      _activeHandle = null;
      _lastDragNorm = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final img = _decodedImage;
    final showLoupe = _activeHandle != null && _activeHandle! < 4;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.isCaptureConfirm ? 'Confirm Edges' : 'Crop & Perspective'),
        actions: [
          TextButton.icon(
            onPressed: () {
              final ordered = CvEngine.orderCorners(_corners);
              Navigator.of(context).pop<List<Offset>>(ordered);
            },
            icon: Icon(
              widget.isCaptureConfirm
                  ? Icons.arrow_forward_rounded
                  : Icons.check_rounded,
              color: Colors.tealAccent,
            ),
            label: Text(
              widget.isCaptureConfirm ? 'Next' : 'Apply',
              style: const TextStyle(
                color: Colors.tealAccent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: img == null
          ? const Center(child: CircularProgressIndicator(color: Colors.tealAccent))
          : Column(
              children: [
                if (_edgesFound != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _edgesFound!
                            ? Colors.tealAccent.withValues(alpha: 0.18)
                            : Colors.amber.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _edgesFound! ? Colors.tealAccent : Colors.amber,
                        ),
                      ),
                      child: Text(
                        _edgesFound!
                            ? 'Edges auto-detected • drag corners or edge bars'
                            : 'No clear edge found • drag handles manually',
                        style: TextStyle(
                          color: _edgesFound! ? Colors.tealAccent : Colors.amber,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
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
                              if (showLoupe)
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
                            : const Icon(
                                Icons.auto_fix_high_rounded,
                                color: Colors.tealAccent,
                              ),
                        label: const Text(
                          'Auto Detect',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _corners = List<Offset>.from(CvEngine.fullCorners);
                          _edgesFound = null;
                        }),
                        icon: const Icon(Icons.crop_free_rounded, color: Colors.white70),
                        label: const Text(
                          'Full Page',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _corners = List<Offset>.from(widget.initialCorners);
                          _edgesFound = widget.autoDetectedFound;
                        }),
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
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      imgRect,
      Paint()..filterQuality = FilterQuality.medium,
    );

    final pts = corners
        .map(
          (c) => Offset(
            imgRect.left + c.dx * imgRect.width,
            imgRect.top + c.dy * imgRect.height,
          ),
        )
        .toList();

    final quadPath = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    final outer = Path()
      ..addRect(imgRect)
      ..addPath(quadPath, Offset.zero)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outer, Paint()..color = Colors.black.withValues(alpha: 0.48));

    canvas.drawPath(
      quadPath,
      Paint()
        ..color = Colors.tealAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    final handleFill = Paint()..color = Colors.tealAccent;
    final handleBorder = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;

    // 4 draggable midpoint edge pill bars
    for (var i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      final mid = Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5);
      final dir = b - a;
      final angle = dir.direction;
      final active = activeHandle == 4 + i;
      canvas.save();
      canvas.translate(mid.dx, mid.dy);
      canvas.rotate(angle);
      final rrect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: active ? 28 : 22, height: active ? 9 : 7),
        const Radius.circular(6),
      );
      canvas.drawRRect(rrect, handleFill);
      canvas.drawRRect(rrect, handleBorder);
      canvas.restore();
    }

    // 4 draggable corner circles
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
