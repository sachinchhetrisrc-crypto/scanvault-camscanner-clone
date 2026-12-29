import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_helper.dart';
import '../../../core/image_processing/annotation_baker.dart';
import '../../../core/image_processing/image_filters.dart';
import '../../../core/models/annotation_item.dart';
import '../../../core/models/scan_document.dart';
import '../../../core/models/scan_page.dart';
import '../../../core/models/watermark_config.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/storage/file_storage_service.dart';
import 'annotation_canvas.dart';
import 'crop_screen.dart';
import 'watermark_sheet.dart';

class PageEditorScreen extends ConsumerStatefulWidget {
  const PageEditorScreen({
    super.key,
    required this.document,
    required this.page,
  });

  final ScanDocument document;
  final ScanPage page;

  @override
  ConsumerState<PageEditorScreen> createState() => _PageEditorScreenState();
}

class _PageEditorScreenState extends ConsumerState<PageEditorScreen> {
  late ScanPage _page;
  final List<ScanPage> _undoStack = [];
  final List<ScanPage> _redoStack = [];

  Uint8List? _previewBytes;
  Uint8List? _originalCompareBytes;
  bool _comparingOriginal = false;
  bool _rendering = false;
  int _activeTab = 0; // 0 = Filters, 1 = Adjust, 2 = Tools

  @override
  void initState() {
    super.initState();
    _page = widget.page;
    _loadInitialPreview();
  }

  void _pushUndo() {
    _undoStack.add(_page);
    if (_undoStack.length > 25) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty || _rendering) return;
    _redoStack.add(_page);
    _page = _undoStack.removeLast();
    _originalCompareBytes = null;
    await _rerender();
  }

  Future<void> _redo() async {
    if (_redoStack.isEmpty || _rendering) return;
    _undoStack.add(_page);
    _page = _redoStack.removeLast();
    _originalCompareBytes = null;
    await _rerender();
  }

  Future<void> _loadInitialPreview() async {
    final f = File(_page.processedPath);
    if (await f.exists()) {
      final bytes = await f.readAsBytes();
      if (mounted) setState(() => _previewBytes = bytes);
    } else {
      await _rerender();
    }
  }

  Future<void> _startCompare() async {
    if (_originalCompareBytes == null) {
      final res = await AnnotationBaker.renderOriginalComparison(_page);
      if (res.bytes.isNotEmpty) {
        _originalCompareBytes = res.bytes;
      }
    }
    if (mounted && _originalCompareBytes != null) {
      setState(() => _comparingOriginal = true);
    }
  }

  void _endCompare() {
    if (_comparingOriginal && mounted) {
      setState(() => _comparingOriginal = false);
    }
  }

  Future<void> _rerender({bool persist = false}) async {
    setState(() => _rendering = true);
    try {
      final result = await AnnotationBaker.renderFullPage(
        _page,
        maxDimension: persist ? 2000 : 1200,
        jpegQuality: persist ? 90 : 82,
      );
      if (persist && result.bytes.isNotEmpty) {
        final path = await FileStorageService.instance
            .saveProcessedBytes(_page.id, result.bytes);
        _page = _page.copyWith(
          processedPath: path,
          width: result.width,
          height: result.height,
        );
        await DatabaseHelper.instance.updatePage(_page);
        await ref.read(documentsProvider.notifier).refresh();
      }
      if (mounted && result.bytes.isNotEmpty) {
        setState(() => _previewBytes = result.bytes);
      }
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  Future<void> _applyFilterToAllPages() async {
    setState(() => _rendering = true);
    try {
      final freshDoc =
          await DatabaseHelper.instance.getDocumentById(widget.document.id);
      if (freshDoc == null) return;
      for (final p in freshDoc.pages) {
        final updated = p.copyWith(
          filter: _page.filter,
          brightness: _page.brightness,
          contrast: _page.contrast,
          sharpness: _page.sharpness,
        );
        final res = await AnnotationBaker.renderFullPage(updated);
        if (res.bytes.isNotEmpty) {
          final path = await FileStorageService.instance
              .saveProcessedBytes(updated.id, res.bytes);
          await DatabaseHelper.instance.updatePage(
            updated.copyWith(
              processedPath: path,
              width: res.width,
              height: res.height,
            ),
          );
        }
      }
      await ref.read(documentsProvider.notifier).refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Applied "${_page.filter.label}" to all ${freshDoc.pages.length} pages',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  Future<void> _autoDeskew() async {
    setState(() => _rendering = true);
    try {
      final base = await AnnotationBaker.renderOriginalComparison(
        _page.copyWith(deskewDegrees: 0.0),
        maxDimension: 600,
        jpegQuality: 85,
      );
      if (base.bytes.isEmpty) return;
      final angle = await ImageFilters.estimateSkewAngleInIsolate(base.bytes);
      _pushUndo();
      _originalCompareBytes = null;
      _page = _page.copyWith(deskewDegrees: angle);
      await _rerender();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              angle.abs() < 0.25
                  ? 'Page is already straight (0.0°)'
                  : 'Auto-deskewed by ${angle.toStringAsFixed(2)}°',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  Future<void> _openCrop() async {
    final corners = await Navigator.of(context).push<List<Offset>>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          originalPath: _page.originalPath,
          initialCorners: _page.cropCorners,
        ),
      ),
    );
    if (corners != null) {
      _pushUndo();
      _originalCompareBytes = null;
      _page = _page.copyWith(cropCorners: corners);
      await _rerender(persist: true);
    }
  }

  /// Opens the annotation editor on a CLEAN base layer (no previously baked
  /// annotations/watermarks) so all existing marks remain 100% editable.
  Future<void> _openAnnotate([MarkupTool initial = MarkupTool.pen]) async {
    setState(() => _rendering = true);
    final baseRes = await AnnotationBaker.renderBasePage(
      _page,
      maxDimension: 1600,
      jpegQuality: 88,
    );
    if (mounted) setState(() => _rendering = false);
    if (!mounted || baseRes.bytes.isEmpty) return;

    final items = await Navigator.of(context).push<List<AnnotationItem>>(
      MaterialPageRoute(
        builder: (_) => AnnotationEditorScreen(
          backgroundImageBytes: baseRes.bytes,
          initialAnnotations: _page.annotations,
          initialTool: initial,
        ),
      ),
    );
    if (items != null) {
      _pushUndo();
      _page = _page.copyWith(annotations: items);
      await _rerender(persist: true);
    }
  }

  Future<void> _openWatermark() async {
    final wm = await showModalBottomSheet<WatermarkConfig>(
      context: context,
      isScrollControlled: true,
      builder: (_) => WatermarkSheet(initial: _page.watermark),
    );
    if (wm != null) {
      _pushUndo();
      _page = _page.copyWith(watermark: wm);
      await _rerender(persist: true);
    }
  }

  Future<void> _saveAndClose() async {
    await _rerender(persist: true);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final activeBytes = _comparingOriginal && _originalCompareBytes != null
        ? _originalCompareBytes
        : _previewBytes;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Edit Page'),
        actions: [
          IconButton(
            tooltip: 'Undo',
            icon: const Icon(Icons.undo_rounded),
            onPressed: _undoStack.isEmpty || _rendering ? null : _undo,
          ),
          IconButton(
            tooltip: 'Redo',
            icon: const Icon(Icons.redo_rounded),
            onPressed: _redoStack.isEmpty || _rendering ? null : _redo,
          ),
          IconButton(
            tooltip: 'Rotate Left 90°',
            icon: const Icon(Icons.rotate_left_rounded),
            onPressed: _rendering
                ? null
                : () {
                    _pushUndo();
                    _originalCompareBytes = null;
                    _page = _page.copyWith(
                      rotationQuarter: (_page.rotationQuarter + 3) % 4,
                    );
                    _rerender();
                  },
          ),
          IconButton(
            tooltip: 'Rotate Right 90°',
            icon: const Icon(Icons.rotate_right_rounded),
            onPressed: _rendering
                ? null
                : () {
                    _pushUndo();
                    _originalCompareBytes = null;
                    _page = _page.copyWith(
                      rotationQuarter: (_page.rotationQuarter + 1) % 4,
                    );
                    _rerender();
                  },
          ),
          TextButton(
            onPressed: _rendering ? null : _saveAndClose,
            child: const Text(
              'Save',
              style: TextStyle(color: Colors.tealAccent, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Live Preview with Press-and-Hold Before/After Compare
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (activeBytes != null)
                  InteractiveViewer(
                    minScale: 1,
                    maxScale: 4,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Image.memory(activeBytes, fit: BoxFit.contain),
                      ),
                    ),
                  )
                else
                  const Center(
                    child: CircularProgressIndicator(color: Colors.tealAccent),
                  ),

                // Before/After Compare Hold Button
                if (_previewBytes != null)
                  Positioned(
                    right: 14,
                    bottom: 14,
                    child: GestureDetector(
                      onTapDown: (_) => _startCompare(),
                      onTapUp: (_) => _endCompare(),
                      onTapCancel: _endCompare,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: _comparingOriginal
                              ? Colors.tealAccent
                              : Colors.black.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.tealAccent.withValues(alpha: 0.8),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.compare_rounded,
                              size: 16,
                              color: _comparingOriginal ? Colors.black : Colors.white,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _comparingOriginal ? 'ORIGINAL' : 'Hold Compare',
                              style: TextStyle(
                                color: _comparingOriginal ? Colors.black : Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                if (_rendering)
                  Container(
                    color: Colors.black38,
                    child: const Center(
                      child: CircularProgressIndicator(color: Colors.tealAccent),
                    ),
                  ),
              ],
            ),
          ),

          // Control Panel
          Container(
            color: const Color(0xFF14181D),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_activeTab == 0) _buildFiltersPanel(),
                  if (_activeTab == 1) _buildAdjustPanel(),
                  if (_activeTab == 2) _buildToolsPanel(),
                  const Divider(height: 1, color: Colors.white12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _TabButton(
                        icon: Icons.auto_awesome_rounded,
                        label: 'Filters',
                        selected: _activeTab == 0,
                        onTap: () => setState(() => _activeTab = 0),
                      ),
                      _TabButton(
                        icon: Icons.tune_rounded,
                        label: 'Adjust',
                        selected: _activeTab == 1,
                        onTap: () => setState(() => _activeTab = 1),
                      ),
                      _TabButton(
                        icon: Icons.edit_note_rounded,
                        label: 'Markup',
                        selected: _activeTab == 2,
                        onTap: () => setState(() => _activeTab = 2),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFiltersPanel() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      child: Column(
        children: [
          SizedBox(
            height: 62,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: DocumentFilter.values.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final f = DocumentFilter.values[i];
                final selected = _page.filter == f;
                return ChoiceChip(
                  label: Text(f.label),
                  selected: selected,
                  selectedColor: Colors.tealAccent,
                  backgroundColor: Colors.white10,
                  labelStyle: TextStyle(
                    color: selected ? Colors.black : Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                  side: BorderSide.none,
                  onSelected: (_) {
                    _pushUndo();
                    setState(() => _page = _page.copyWith(filter: f));
                    _rerender();
                  },
                );
              },
            ),
          ),
          if (widget.document.pages.length > 1)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _rendering ? null : _applyFilterToAllPages,
                icon: const Icon(Icons.copy_all_rounded, size: 16, color: Colors.tealAccent),
                label: const Text(
                  'Apply Filter to All Pages',
                  style: TextStyle(color: Colors.tealAccent, fontSize: 12),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAdjustPanel() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SliderRow(
            label: 'Brightness',
            value: _page.brightness,
            min: -0.6,
            max: 0.6,
            onChangeStart: (_) => _pushUndo(),
            onChanged: (v) => setState(() => _page = _page.copyWith(brightness: v)),
            onChangeEnd: (_) => _rerender(),
          ),
          _SliderRow(
            label: 'Contrast',
            value: _page.contrast,
            min: -0.5,
            max: 0.6,
            onChangeStart: (_) => _pushUndo(),
            onChanged: (v) => setState(() => _page = _page.copyWith(contrast: v)),
            onChangeEnd: (_) => _rerender(),
          ),
          _SliderRow(
            label: 'Sharpness',
            value: _page.sharpness,
            min: 0.0,
            max: 1.0,
            onChangeStart: (_) => _pushUndo(),
            onChanged: (v) => setState(() => _page = _page.copyWith(sharpness: v)),
            onChangeEnd: (_) => _rerender(),
          ),
          _SliderRow(
            label: 'Deskew (°)',
            value: _page.deskewDegrees,
            min: -15.0,
            max: 15.0,
            onChangeStart: (_) => _pushUndo(),
            onChanged: (v) => setState(() => _page = _page.copyWith(deskewDegrees: v)),
            onChangeEnd: (_) {
              _originalCompareBytes = null;
              _rerender();
            },
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _rendering ? null : _autoDeskew,
              icon: const Icon(Icons.straighten_rounded, size: 16, color: Colors.tealAccent),
              label: const Text(
                'Auto Deskew',
                style: TextStyle(color: Colors.tealAccent, fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolsPanel() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceEvenly,
        spacing: 12,
        runSpacing: 12,
        children: [
          _ToolAction(
            icon: Icons.crop_rounded,
            label: 'Crop',
            onTap: _openCrop,
          ),
          _ToolAction(
            icon: Icons.draw_rounded,
            label: 'Signature',
            onTap: () => _openAnnotate(MarkupTool.signature),
          ),
          _ToolAction(
            icon: Icons.approval_rounded,
            label: 'Stamp',
            onTap: () => _openAnnotate(MarkupTool.stamp),
          ),
          _ToolAction(
            icon: Icons.branding_watermark_rounded,
            label: 'Watermark',
            onTap: _openWatermark,
          ),
          _ToolAction(
            icon: Icons.edit_rounded,
            label: 'Draw/Note',
            onTap: () => _openAnnotate(MarkupTool.pen),
          ),
          _ToolAction(
            icon: Icons.rectangle_rounded,
            label: 'Blackout',
            onTap: () => _openAnnotate(MarkupTool.solidRedact),
          ),
          _ToolAction(
            icon: Icons.blur_on_rounded,
            label: 'Mosaic',
            onTap: () => _openAnnotate(MarkupTool.mosaic),
          ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChangeStart: onChangeStart,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
          SizedBox(
            width: 42,
            child: Text(
              value.toStringAsFixed(1),
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.tealAccent, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: selected ? Colors.tealAccent : Colors.white54, size: 22),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.tealAccent : Colors.white54,
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolAction extends StatelessWidget {
  const _ToolAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        width: 72,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.tealAccent, size: 22),
            const SizedBox(height: 5),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
