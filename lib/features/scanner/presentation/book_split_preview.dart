import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/image_processing/stitch_service.dart';

class BookSplitPreviewScreen extends StatefulWidget {
  const BookSplitPreviewScreen({
    super.key,
    required this.spreadBytes,
  });

  final Uint8List spreadBytes;

  @override
  State<BookSplitPreviewScreen> createState() => _BookSplitPreviewScreenState();
}

class _BookSplitPreviewScreenState extends State<BookSplitPreviewScreen> {
  double _splitRatio = 0.5;
  bool _splitting = false;

  Future<void> _confirmSplit() async {
    setState(() => _splitting = true);
    final result = await StitchService.splitBookSpread(
      widget.spreadBytes,
      splitRatio: _splitRatio,
    );
    if (!mounted) return;
    Navigator.of(context).pop<List<Uint8List>>([result.left, result.right]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Split Book Spread'),
        actions: [
          TextButton.icon(
            onPressed: _splitting ? null : _confirmSplit,
            icon: _splitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.tealAccent,
                    ),
                  )
                : const Icon(Icons.content_cut_rounded, color: Colors.tealAccent),
            label: const Text(
              'Split into 2',
              style: TextStyle(color: Colors.tealAccent, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Center(
                    child: GestureDetector(
                      onHorizontalDragUpdate: (details) {
                        setState(() {
                          _splitRatio = (_splitRatio +
                                  details.delta.dx / constraints.maxWidth)
                              .clamp(0.25, 0.75);
                        });
                      },
                      child: Stack(
                        fit: StackFit.loose,
                        children: [
                          Image.memory(
                            widget.spreadBytes,
                            fit: BoxFit.contain,
                          ),
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _SplitLinePainter(ratio: _splitRatio),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
            color: const Color(0xFF14181D),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.menu_book_rounded, color: Colors.tealAccent, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      'Center Split Line: ${(_splitRatio * 100).round()}%',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => setState(() => _splitRatio = 0.5),
                      child: const Text('Reset'),
                    ),
                  ],
                ),
                Slider(
                  value: _splitRatio,
                  min: 0.25,
                  max: 0.75,
                  onChanged: (v) => setState(() => _splitRatio = v),
                ),
                const Text(
                  'Drag the spine line to match the book fold, then tap "Split into 2".',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SplitLinePainter extends CustomPainter {
  const _SplitLinePainter({required this.ratio});
  final double ratio;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width * ratio;
    final linePaint = Paint()
      ..color = Colors.tealAccent
      ..strokeWidth = 2.5;

    // Dashed vertical center spine
    const dashH = 10.0;
    const gapH = 6.0;
    double y = 0;
    while (y < size.height) {
      canvas.drawLine(Offset(x, y), Offset(x, (y + dashH).clamp(0, size.height)), linePaint);
      y += dashH + gapH;
    }

    // Page labels
    _drawBadge(canvas, Offset(x * 0.5, 24), 'PAGE 1');
    _drawBadge(canvas, Offset(x + (size.width - x) * 0.5, 24), 'PAGE 2');
  }

  void _drawBadge(Canvas canvas, Offset center, String label) {
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final rect = Rect.fromCenter(
      center: center,
      width: tp.width + 16,
      height: tp.height + 8,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(12)),
      Paint()..color = Colors.black.withValues(alpha: 0.65),
    );
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _SplitLinePainter oldDelegate) =>
      oldDelegate.ratio != ratio;
}
