import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/models/signature_item.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/storage/file_storage_service.dart';

class _SigStroke {
  _SigStroke({required this.points, required this.color, required this.width});
  final List<Offset> points;
  final Color color;
  final double width;
}

class SignaturePadScreen extends ConsumerStatefulWidget {
  const SignaturePadScreen({super.key, this.pickMode = false});

  /// When true, returns the selected/created [SignatureItem] via Navigator.pop.
  final bool pickMode;

  @override
  ConsumerState<SignaturePadScreen> createState() => _SignaturePadScreenState();
}

class _SignaturePadScreenState extends ConsumerState<SignaturePadScreen> {
  final List<_SigStroke> _strokes = [];
  Color _penColor = const Color(0xFF111827);
  double _strokeWidth = 4.0;
  bool _saving = false;

  static const _colors = [
    Color(0xFF111827),
    Color(0xFF1565C0),
    Color(0xFFC62828),
    Color(0xFF00695C),
  ];

  Future<void> _saveSignature(Size canvasSize) async {
    if (_strokes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please draw a signature first')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      // Find tight bounding box around strokes
      double minX = double.infinity, minY = double.infinity;
      double maxX = double.negativeInfinity, maxY = double.negativeInfinity;
      for (final s in _strokes) {
        for (final p in s.points) {
          if (p.dx < minX) minX = p.dx;
          if (p.dy < minY) minY = p.dy;
          if (p.dx > maxX) maxX = p.dx;
          if (p.dy > maxY) maxY = p.dy;
        }
      }
      const pad = 20.0;
      minX = (minX - pad).clamp(0, canvasSize.width);
      minY = (minY - pad).clamp(0, canvasSize.height);
      maxX = (maxX + pad).clamp(minX + 40, canvasSize.width);
      maxY = (maxY + pad).clamp(minY + 40, canvasSize.height);

      final w = maxX - minX;
      final h = maxY - minY;
      const scale = 2.0;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w * scale, h * scale));
      canvas.scale(scale);
      canvas.translate(-minX, -minY);

      for (final s in _strokes) {
        if (s.points.length < 2) continue;
        final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
        for (var i = 1; i < s.points.length; i++) {
          path.lineTo(s.points[i].dx, s.points[i].dy);
        }
        canvas.drawPath(
          path,
          Paint()
            ..color = s.color
            ..strokeWidth = s.width
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke,
        );
      }

      final picture = recorder.endRecording();
      final image = await picture.toImage((w * scale).round(), (h * scale).round());
      final pngBytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (pngBytes == null) return;

      final id = const Uuid().v4();
      final path = await FileStorageService.instance.saveSignatureBytes(
        id,
        pngBytes.buffer.asUint8List(),
      );
      final item = SignatureItem(
        id: id,
        name: 'Signature ${DateTime.now().month}/${DateTime.now().day}',
        pngPath: path,
        createdAt: DateTime.now(),
      );
      await ref.read(signaturesProvider.notifier).addSignature(item);

      if (!mounted) return;
      setState(() => _strokes.clear());
      if (widget.pickMode) {
        Navigator.of(context).pop<SignatureItem>(item);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Signature saved locally')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final savedSigs = ref.watch(signaturesProvider).value ?? const [];
    Size lastCanvasSize = const Size(360, 220);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.pickMode ? 'Select or Draw Signature' : 'E-Signatures'),
        actions: [
          if (_strokes.isNotEmpty)
            IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo_rounded),
              onPressed: () => setState(() => _strokes.removeLast()),
            ),
          if (_strokes.isNotEmpty)
            IconButton(
              tooltip: 'Clear',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () => setState(() => _strokes.clear()),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Drawing pad
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Draw your signature',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 220,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        lastCanvasSize =
                            Size(constraints.maxWidth, constraints.maxHeight);
                        return GestureDetector(
                          onPanStart: (d) {
                            setState(() {
                              _strokes.add(
                                _SigStroke(
                                  points: [d.localPosition],
                                  color: _penColor,
                                  width: _strokeWidth,
                                ),
                              );
                            });
                          },
                          onPanUpdate: (d) {
                            setState(() {
                              _strokes.last.points.add(d.localPosition);
                            });
                          },
                          child: CustomPaint(
                            size: lastCanvasSize,
                            painter: _SignaturePainter(strokes: _strokes),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      ..._colors.map(
                        (c) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => setState(() => _penColor = c),
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _penColor == c
                                      ? Colors.tealAccent
                                      : Colors.grey.shade300,
                                  width: _penColor == c ? 3 : 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Slider(
                          value: _strokeWidth,
                          min: 1.5,
                          max: 10.0,
                          onChanged: (v) => setState(() => _strokeWidth = v),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : () => _saveSignature(lastCanvasSize),
                      icon: const Icon(Icons.save_rounded),
                      label: Text(widget.pickMode ? 'Save & Use Signature' : 'Save Signature'),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Saved signatures list
          const SizedBox(height: 20),
          Text(
            'Saved Signatures (${savedSigs.length})',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 10),
          if (savedSigs.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'No saved signatures yet.\nSignatures stay 100% local on your device.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey),
                  ),
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.6,
              ),
              itemCount: savedSigs.length,
              itemBuilder: (_, i) {
                final sig = savedSigs[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: widget.pickMode
                      ? () => Navigator.of(context).pop<SignatureItem>(sig)
                      : null,
                  child: Card(
                    child: Stack(
                      children: [
                        Container(
                          width: double.infinity,
                          height: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Image.file(
                            File(sig.pngPath),
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) =>
                                const Icon(Icons.broken_image_rounded),
                          ),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18, color: Colors.red),
                            onPressed: () =>
                                ref.read(signaturesProvider.notifier).deleteSignature(sig),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _SignaturePainter extends CustomPainter {
  const _SignaturePainter({required this.strokes});
  final List<_SigStroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    // Baseline hint
    final linePaint = Paint()
      ..color = Colors.grey.shade200
      ..strokeWidth = 1.2;
    canvas.drawLine(
      Offset(20, size.height * 0.72),
      Offset(size.width - 20, size.height * 0.72),
      linePaint,
    );

    for (final s in strokes) {
      if (s.points.length < 2) continue;
      final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
      for (var i = 1; i < s.points.length; i++) {
        path.lineTo(s.points[i].dx, s.points[i].dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = s.color
          ..strokeWidth = s.width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}
