import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/models/annotation_item.dart';
import 'signature_pad_screen.dart';

enum MarkupTool {
  pen('Pen', Icons.edit_rounded),
  highlighter('Highlight', Icons.brush_rounded),
  mosaic('Redact', Icons.blur_on_rounded),
  text('Text', Icons.text_fields_rounded),
  signature('Sign', Icons.draw_rounded);

  const MarkupTool(this.label, this.icon);
  final String label;
  final IconData icon;
}

class AnnotationEditorScreen extends StatefulWidget {
  const AnnotationEditorScreen({
    super.key,
    required this.backgroundImagePath,
    required this.initialAnnotations,
    this.initialTool = MarkupTool.pen,
  });

  final String backgroundImagePath;
  final List<AnnotationItem> initialAnnotations;
  final MarkupTool initialTool;

  @override
  State<AnnotationEditorScreen> createState() => _AnnotationEditorScreenState();
}

class _AnnotationEditorScreenState extends State<AnnotationEditorScreen> {
  late List<AnnotationItem> _items;
  late MarkupTool _tool;
  int _colorValue = 0xFFC62828;
  double _strokeWidth = 0.008;
  AnnotationItem? _activeStroke;
  String? _selectedItemId;

  static const _penColors = [
    0xFF111827,
    0xFFC62828,
    0xFF1565C0,
    0xFF00897B,
    0xFFFBC02D,
  ];

  @override
  void initState() {
    super.initState();
    _items = List<AnnotationItem>.from(widget.initialAnnotations);
    _tool = widget.initialTool;
    if (_tool == MarkupTool.highlighter) {
      _colorValue = 0xFFFBC02D;
      _strokeWidth = 0.028;
    } else if (_tool == MarkupTool.mosaic) {
      _strokeWidth = 0.024;
    }
  }

  Future<void> _selectTool(MarkupTool tool) async {
    if (tool == MarkupTool.signature) {
      final sig = await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SignaturePadScreen(pickMode: true)),
      );
      if (sig != null && mounted) {
        final item = AnnotationItem(
          id: const Uuid().v4(),
          type: AnnotationType.signature,
          position: const Offset(0.5, 0.72),
          scale: 0.34,
          rotation: 0.0,
          signaturePath: sig.pngPath,
        );
        setState(() {
          _items.add(item);
          _selectedItemId = item.id;
          _tool = MarkupTool.signature;
        });
      }
      return;
    }

    if (tool == MarkupTool.text) {
      await _addTextDialog();
      return;
    }

    setState(() {
      _tool = tool;
      _selectedItemId = null;
      if (tool == MarkupTool.highlighter) {
        _colorValue = 0xFFFBC02D;
        _strokeWidth = 0.028;
      } else if (tool == MarkupTool.mosaic) {
        _strokeWidth = 0.026;
      } else {
        if (_colorValue == 0xFFFBC02D) _colorValue = 0xFFC62828;
        _strokeWidth = 0.008;
      }
    });
  }

  Future<void> _addTextDialog() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Text Box'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Enter note or label...'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (text != null && text.isNotEmpty) {
      final item = AnnotationItem(
        id: const Uuid().v4(),
        type: AnnotationType.text,
        text: text,
        colorValue: _colorValue,
        fontSize: 0.042,
        position: const Offset(0.5, 0.5),
      );
      setState(() {
        _items.add(item);
        _selectedItemId = item.id;
        _tool = MarkupTool.text;
      });
    }
  }

  void _updateItem(AnnotationItem updated) {
    final idx = _items.indexWhere((e) => e.id == updated.id);
    if (idx == -1) return;
    setState(() {
      _items[idx] = updated;
    });
  }

  void _deleteSelected() {
    if (_selectedItemId == null) return;
    setState(() {
      _items.removeWhere((e) => e.id == _selectedItemId);
      _selectedItemId = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selected = _items.where((e) => e.id == _selectedItemId).firstOrNull;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Annotate & Sign'),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo_rounded),
              onPressed: () => setState(() {
                _items.removeLast();
                _selectedItemId = null;
              }),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop<List<AnnotationItem>>(_items),
            child: const Text(
              'Done',
              style: TextStyle(color: Colors.tealAccent, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Canvas Area
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return AspectRatio(
                      aspectRatio: 0.72,
                      child: LayoutBuilder(
                        builder: (ctx, box) {
                          final size = Size(box.maxWidth, box.maxHeight);
                          final isStrokeTool = _tool == MarkupTool.pen ||
                              _tool == MarkupTool.highlighter ||
                              _tool == MarkupTool.mosaic;

                          return GestureDetector(
                            onPanStart: isStrokeTool
                                ? (d) {
                                    final pt = Offset(
                                      (d.localPosition.dx / size.width).clamp(0.0, 1.0),
                                      (d.localPosition.dy / size.height).clamp(0.0, 1.0),
                                    );
                                    setState(() {
                                      _activeStroke = AnnotationItem(
                                        id: const Uuid().v4(),
                                        type: switch (_tool) {
                                          MarkupTool.highlighter =>
                                            AnnotationType.highlighter,
                                          MarkupTool.mosaic => AnnotationType.mosaic,
                                          _ => AnnotationType.pen,
                                        },
                                        points: [pt],
                                        colorValue: _tool == MarkupTool.mosaic
                                            ? 0xFF607D8B
                                            : _colorValue,
                                        strokeWidth: _strokeWidth,
                                        opacity: _tool == MarkupTool.highlighter
                                            ? 0.42
                                            : _tool == MarkupTool.mosaic
                                                ? 0.72
                                                : 1.0,
                                      );
                                    });
                                  }
                                : null,
                            onPanUpdate: isStrokeTool
                                ? (d) {
                                    if (_activeStroke == null) return;
                                    final pt = Offset(
                                      (d.localPosition.dx / size.width).clamp(0.0, 1.0),
                                      (d.localPosition.dy / size.height).clamp(0.0, 1.0),
                                    );
                                    setState(() {
                                      _activeStroke = _activeStroke!.copyWith(
                                        points: [..._activeStroke!.points, pt],
                                      );
                                    });
                                  }
                                : null,
                            onPanEnd: isStrokeTool
                                ? (_) {
                                    if (_activeStroke != null) {
                                      setState(() {
                                        _items.add(_activeStroke!);
                                        _activeStroke = null;
                                      });
                                    }
                                  }
                                : null,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Container(
                                  color: Colors.white,
                                  child: Image.file(
                                    File(widget.backgroundImagePath),
                                    fit: BoxFit.fill,
                                  ),
                                ),
                                IgnorePointer(
                                  child: CustomPaint(
                                    painter: _StrokeOverlayPainter(
                                      items: [
                                        ..._items.where(
                                          (e) =>
                                              e.type == AnnotationType.pen ||
                                              e.type == AnnotationType.highlighter ||
                                              e.type == AnnotationType.mosaic,
                                        ),
                                        ?_activeStroke,
                                      ],
                                    ),
                                  ),
                                ),
                                // Draggable Text & Signature items
                                ..._items
                                    .where(
                                      (e) =>
                                          e.type == AnnotationType.text ||
                                          e.type == AnnotationType.signature,
                                    )
                                    .map((item) {
                                  final isSel = item.id == _selectedItemId;
                                  return Positioned(
                                    left: item.position.dx * size.width - 70,
                                    top: item.position.dy * size.height - 32,
                                    child: GestureDetector(
                                      onTap: () =>
                                          setState(() => _selectedItemId = item.id),
                                      onPanUpdate: (d) {
                                        final nx = (item.position.dx +
                                                d.delta.dx / size.width)
                                            .clamp(0.05, 0.95);
                                        final ny = (item.position.dy +
                                                d.delta.dy / size.height)
                                            .clamp(0.05, 0.95);
                                        _updateItem(
                                          item.copyWith(position: Offset(nx, ny)),
                                        );
                                        setState(() => _selectedItemId = item.id);
                                      },
                                      child: Transform.rotate(
                                        angle: item.rotation,
                                        child: Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: isSel
                                              ? BoxDecoration(
                                                  border: Border.all(
                                                    color: Colors.tealAccent,
                                                    width: 1.5,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                )
                                              : null,
                                          child: item.type == AnnotationType.text
                                              ? Text(
                                                  item.text ?? '',
                                                  style: TextStyle(
                                                    color: Color(item.colorValue),
                                                    fontSize: item.fontSize *
                                                        math.min(
                                                          size.width,
                                                          size.height,
                                                        ),
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                )
                                              : (item.signaturePath != null &&
                                                      File(item.signaturePath!)
                                                          .existsSync())
                                                  ? Image.file(
                                                      File(item.signaturePath!),
                                                      width: item.scale * size.width,
                                                      fit: BoxFit.contain,
                                                    )
                                                  : const Icon(Icons.draw_rounded),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
          ),

          // Context bar for selected Text / Signature resize & rotate
          if (selected != null)
            Container(
              color: const Color(0xFF1A222B),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  const Text('Size', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  Expanded(
                    child: Slider(
                      value: selected.type == AnnotationType.signature
                          ? selected.scale
                          : selected.fontSize,
                      min: selected.type == AnnotationType.signature ? 0.14 : 0.02,
                      max: selected.type == AnnotationType.signature ? 0.72 : 0.10,
                      onChanged: (v) => _updateItem(
                        selected.type == AnnotationType.signature
                            ? selected.copyWith(scale: v)
                            : selected.copyWith(fontSize: v),
                      ),
                    ),
                  ),
                  const Text('Rot', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  Expanded(
                    child: Slider(
                      value: selected.rotation,
                      min: -math.pi / 2,
                      max: math.pi / 2,
                      onChanged: (v) => _updateItem(selected.copyWith(rotation: v)),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                    onPressed: _deleteSelected,
                  ),
                ],
              ),
            )
          else if (_tool == MarkupTool.pen || _tool == MarkupTool.highlighter)
            Container(
              color: const Color(0xFF14181D),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  ..._penColors.map(
                    (c) => Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: GestureDetector(
                        onTap: () => setState(() => _colorValue = c),
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _colorValue == c
                                  ? Colors.tealAccent
                                  : Colors.white24,
                              width: _colorValue == c ? 2.5 : 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: _strokeWidth,
                      min: 0.004,
                      max: 0.04,
                      onChanged: (v) => setState(() => _strokeWidth = v),
                    ),
                  ),
                ],
              ),
            )
          else if (_tool == MarkupTool.mosaic)
            Container(
              color: const Color(0xFF14181D),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.blur_on_rounded, color: Colors.tealAccent, size: 18),
                  const SizedBox(width: 8),
                  const Text(
                    'Brush size (pixelated on Save)',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  Expanded(
                    child: Slider(
                      value: _strokeWidth,
                      min: 0.012,
                      max: 0.055,
                      onChanged: (v) => setState(() => _strokeWidth = v),
                    ),
                  ),
                ],
              ),
            ),

          // Tool Picker
          Container(
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: MarkupTool.values.map((t) {
                final active = _tool == t;
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _selectTool(t),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          t.icon,
                          color: active ? Colors.tealAccent : Colors.white70,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          t.label,
                          style: TextStyle(
                            color: active ? Colors.tealAccent : Colors.white70,
                            fontSize: 11,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}

class _StrokeOverlayPainter extends CustomPainter {
  const _StrokeOverlayPainter({required this.items});
  final List<AnnotationItem> items;

  @override
  void paint(Canvas canvas, Size size) {
    final minDim = math.min(size.width, size.height);
    for (final item in items) {
      if (item.points.length < 2) continue;
      final path = Path()
        ..moveTo(item.points.first.dx * size.width, item.points.first.dy * size.height);
      for (var i = 1; i < item.points.length; i++) {
        path.lineTo(item.points[i].dx * size.width, item.points[i].dy * size.height);
      }
      final paint = Paint()
        ..color = Color(item.colorValue).withValues(alpha: item.opacity)
        ..strokeWidth = item.strokeWidth * minDim
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StrokeOverlayPainter oldDelegate) => true;
}
