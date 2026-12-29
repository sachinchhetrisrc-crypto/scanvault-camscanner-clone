import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/models/annotation_item.dart';
import 'signature_pad_screen.dart';

enum MarkupTool {
  pen('Pen', Icons.edit_rounded),
  highlighter('Highlight', Icons.brush_rounded),
  mosaic('Mosaic', Icons.blur_on_rounded),
  solidRedact('Blackout', Icons.rectangle_rounded),
  text('Text', Icons.text_fields_rounded),
  stamp('Stamp', Icons.approval_rounded),
  signature('Sign', Icons.draw_rounded);

  const MarkupTool(this.label, this.icon);
  final String label;
  final IconData icon;
}

class AnnotationEditorScreen extends StatefulWidget {
  const AnnotationEditorScreen({
    super.key,
    required this.backgroundImageBytes,
    required this.initialAnnotations,
    this.initialTool = MarkupTool.pen,
  });

  /// Clean, non-destructive base page image (without baked annotations).
  final Uint8List backgroundImageBytes;
  final List<AnnotationItem> initialAnnotations;
  final MarkupTool initialTool;

  @override
  State<AnnotationEditorScreen> createState() => _AnnotationEditorScreenState();
}

class _AnnotationEditorScreenState extends State<AnnotationEditorScreen> {
  late List<AnnotationItem> _items;
  final List<List<AnnotationItem>> _undoStack = [];
  final List<List<AnnotationItem>> _redoStack = [];

  late MarkupTool _tool;
  int _colorValue = 0xFFC62828;
  int _redactColorValue = 0xFF000000;
  double _strokeWidth = 0.008;
  AnnotationItem? _activeStroke;
  String? _selectedItemId;
  bool _capturedDragSnapshot = false;
  double _aspectRatio = 0.72;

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
    _decodeAspectRatio();
  }

  Future<void> _decodeAspectRatio() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.backgroundImageBytes);
      final frame = await codec.getNextFrame();
      final ratio = frame.image.width / math.max(1, frame.image.height);
      if (mounted && ratio > 0.1 && ratio < 10) {
        setState(() => _aspectRatio = ratio);
      }
    } catch (_) {}
  }

  void _pushUndoSnapshot() {
    _undoStack.add(List<AnnotationItem>.from(_items));
    if (_undoStack.length > 40) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    setState(() {
      _redoStack.add(List<AnnotationItem>.from(_items));
      _items = _undoStack.removeLast();
      _selectedItemId = null;
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    setState(() {
      _undoStack.add(List<AnnotationItem>.from(_items));
      _items = _redoStack.removeLast();
      _selectedItemId = null;
    });
  }

  Future<void> _selectTool(MarkupTool tool) async {
    if (tool == MarkupTool.signature) {
      final sig = await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SignaturePadScreen(pickMode: true)),
      );
      if (sig != null && mounted) {
        _pushUndoSnapshot();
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

    if (tool == MarkupTool.stamp) {
      await _addStampDialog();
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
      } else if (tool == MarkupTool.pen) {
        if (_colorValue == 0xFFFBC02D) _colorValue = 0xFFC62828;
        _strokeWidth = 0.008;
      }
    });
  }

  Future<void> _addStampDialog() async {
    final today = DateFormat('dd MMM yyyy').format(DateTime.now()).toUpperCase();
    final presets = <({String text, int color})>[
      (text: 'PAID', color: 0xFF2E7D32),
      (text: 'APPROVED', color: 0xFF00897B),
      (text: 'CONFIDENTIAL', color: 0xFFC62828),
      (text: 'COPY', color: 0xFF1565C0),
      (text: 'RECEIVED', color: 0xFF6A1B9A),
      (text: 'DRAFT', color: 0xFFEF6C00),
      (text: 'URGENT', color: 0xFFD50000),
      (text: today, color: 0xFF263238),
    ];

    final chosen = await showModalBottomSheet<({String text, int color})>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Add Status / Date Stamp',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: presets.map((p) {
                  return InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => Navigator.of(ctx).pop(p),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: Color(p.color), width: 2.2),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        p.text,
                        style: TextStyle(
                          color: Color(p.color),
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.2,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      _pushUndoSnapshot();
      final item = AnnotationItem(
        id: const Uuid().v4(),
        type: AnnotationType.stamp,
        text: chosen.text,
        colorValue: chosen.color,
        fontSize: 0.045,
        position: const Offset(0.5, 0.25),
        rotation: -0.22,
      );
      setState(() {
        _items.add(item);
        _selectedItemId = item.id;
        _tool = MarkupTool.stamp;
      });
    }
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
      _pushUndoSnapshot();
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
    _pushUndoSnapshot();
    setState(() {
      _items.removeWhere((e) => e.id == _selectedItemId);
      _selectedItemId = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selected = _items.where((e) => e.id == _selectedItemId).firstOrNull;
    final isDrawTool = _tool == MarkupTool.pen ||
        _tool == MarkupTool.highlighter ||
        _tool == MarkupTool.mosaic ||
        _tool == MarkupTool.solidRedact;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Annotate & Sign'),
        actions: [
          IconButton(
            tooltip: 'Undo',
            icon: const Icon(Icons.undo_rounded),
            onPressed: _undoStack.isEmpty ? null : _undo,
          ),
          IconButton(
            tooltip: 'Redo',
            icon: const Icon(Icons.redo_rounded),
            onPressed: _redoStack.isEmpty ? null : _redo,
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
          // Canvas Area matching true image aspect ratio
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: AspectRatio(
                  aspectRatio: _aspectRatio,
                  child: LayoutBuilder(
                    builder: (ctx, box) {
                      final size = Size(box.maxWidth, box.maxHeight);

                      return GestureDetector(
                        onPanStart: isDrawTool
                            ? (d) {
                                final pt = Offset(
                                  (d.localPosition.dx / size.width).clamp(0.0, 1.0),
                                  (d.localPosition.dy / size.height).clamp(0.0, 1.0),
                                );
                                setState(() {
                                  _selectedItemId = null;
                                  _activeStroke = AnnotationItem(
                                    id: const Uuid().v4(),
                                    type: switch (_tool) {
                                      MarkupTool.highlighter =>
                                        AnnotationType.highlighter,
                                      MarkupTool.mosaic => AnnotationType.mosaic,
                                      MarkupTool.solidRedact =>
                                        AnnotationType.solidRedact,
                                      _ => AnnotationType.pen,
                                    },
                                    points: _tool == MarkupTool.solidRedact
                                        ? [pt, pt]
                                        : [pt],
                                    colorValue: _tool == MarkupTool.mosaic
                                        ? 0xFF607D8B
                                        : _tool == MarkupTool.solidRedact
                                            ? _redactColorValue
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
                        onPanUpdate: isDrawTool
                            ? (d) {
                                if (_activeStroke == null) return;
                                final pt = Offset(
                                  (d.localPosition.dx / size.width).clamp(0.0, 1.0),
                                  (d.localPosition.dy / size.height).clamp(0.0, 1.0),
                                );
                                setState(() {
                                  if (_tool == MarkupTool.solidRedact) {
                                    _activeStroke = _activeStroke!.copyWith(
                                      points: [_activeStroke!.points.first, pt],
                                    );
                                  } else {
                                    _activeStroke = _activeStroke!.copyWith(
                                      points: [..._activeStroke!.points, pt],
                                    );
                                  }
                                });
                              }
                            : null,
                        onPanEnd: isDrawTool
                            ? (_) {
                                if (_activeStroke != null) {
                                  _pushUndoSnapshot();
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
                              child: Image.memory(
                                widget.backgroundImageBytes,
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
                                          e.type == AnnotationType.mosaic ||
                                          e.type == AnnotationType.solidRedact,
                                    ),
                                    ?_activeStroke,
                                  ],
                                ),
                              ),
                            ),
                            // Draggable Text, Stamp & Signature items
                            ..._items
                                .where(
                                  (e) =>
                                      e.type == AnnotationType.text ||
                                      e.type == AnnotationType.stamp ||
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
                                  onPanStart: (_) {
                                    _capturedDragSnapshot = false;
                                  },
                                  onPanUpdate: (d) {
                                    if (!_capturedDragSnapshot) {
                                      _pushUndoSnapshot();
                                      _capturedDragSnapshot = true;
                                    }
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
                                              borderRadius: BorderRadius.circular(8),
                                            )
                                          : null,
                                      child: item.type == AnnotationType.stamp
                                          ? Container(
                                              padding: EdgeInsets.symmetric(
                                                horizontal: item.fontSize *
                                                    math.min(size.width, size.height) *
                                                    0.55,
                                                vertical: item.fontSize *
                                                    math.min(size.width, size.height) *
                                                    0.28,
                                              ),
                                              decoration: BoxDecoration(
                                                border: Border.all(
                                                  color: Color(item.colorValue),
                                                  width: math.max(
                                                    2.0,
                                                    item.fontSize *
                                                        math.min(size.width, size.height) *
                                                        0.11,
                                                  ),
                                                ),
                                                borderRadius: BorderRadius.circular(
                                                  item.fontSize *
                                                      math.min(size.width, size.height) *
                                                      0.18,
                                                ),
                                              ),
                                              child: Text(
                                                item.text ?? '',
                                                style: TextStyle(
                                                  color: Color(item.colorValue),
                                                  fontSize: item.fontSize *
                                                      math.min(
                                                        size.width,
                                                        size.height,
                                                      ),
                                                  fontWeight: FontWeight.w900,
                                                  letterSpacing: 1.4,
                                                ),
                                              ),
                                            )
                                          : item.type == AnnotationType.text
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
                      onChangeStart: (_) => _pushUndoSnapshot(),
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
                      onChangeStart: (_) => _pushUndoSnapshot(),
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
                    'Mosaic brush (baked on Save)',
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
            )
          else if (_tool == MarkupTool.solidRedact)
            Container(
              color: const Color(0xFF14181D),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.rectangle_rounded, color: Colors.tealAccent, size: 18),
                  const SizedBox(width: 8),
                  const Text(
                    'Drag box to redact:',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const Spacer(),
                  ChoiceChip(
                    label: const Text('Black'),
                    selected: _redactColorValue == 0xFF000000,
                    onSelected: (_) => setState(() => _redactColorValue = 0xFF000000),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('White'),
                    selected: _redactColorValue == 0xFFFFFFFF,
                    onSelected: (_) => setState(() => _redactColorValue = 0xFFFFFFFF),
                  ),
                ],
              ),
            ),

          // Tool Picker
          Container(
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 20),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: MarkupTool.values.map((t) {
                  final active = _tool == t;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _selectTool(t),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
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
      if (item.type == AnnotationType.solidRedact) {
        final p1 = Offset(
          item.points.first.dx * size.width,
          item.points.first.dy * size.height,
        );
        final p2 = Offset(
          item.points.last.dx * size.width,
          item.points.last.dy * size.height,
        );
        canvas.drawRect(
          Rect.fromPoints(p1, p2),
          Paint()
            ..color = Color(item.colorValue)
            ..style = PaintingStyle.fill,
        );
        continue;
      }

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
