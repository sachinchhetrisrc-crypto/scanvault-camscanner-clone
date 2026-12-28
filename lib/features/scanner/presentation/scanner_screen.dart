import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/image_processing/stitch_service.dart';
import '../../../core/models/scan_document.dart';
import '../../../core/models/scan_page.dart';
import '../../../core/providers/app_providers.dart';
import '../../editor/presentation/document_detail_screen.dart';
import '../services/import_service.dart';
import 'book_split_preview.dart';
import 'id_card_stitch_sheet.dart';
import 'qr_scanner_screen.dart';

enum ScanMode {
  single('Single'),
  batch('Batch'),
  idCard('ID Card'),
  book('Book'),
  qr('QR Code');

  const ScanMode(this.label);
  final String label;
}

class ScannerScreen extends ConsumerStatefulWidget {
  const ScannerScreen({
    super.key,
    this.initialMode = ScanMode.single,
    this.folderId,
    this.isLocked = false,
    this.appendToDocument,
  });

  final ScanMode initialMode;
  final String? folderId;
  final bool isLocked;
  final ScanDocument? appendToDocument;

  @override
  ConsumerState<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends ConsumerState<ScannerScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  int _selectedCameraIdx = 0;

  late ScanMode _mode;
  FlashMode _flashMode = FlashMode.auto;
  ResolutionPreset _resolution = ResolutionPreset.veryHigh;
  bool _showGrid = true;
  bool _autoShutter = false;
  bool _busy = false;
  bool _cameraError = false;
  String _errorMessage = '';

  // Batch session buffer
  final List<Uint8List> _batchCaptures = [];

  // ID card buffer
  Uint8List? _idFrontBytes;

  // Simple non-AI auto-shutter stability countdown
  Timer? _autoShutterTimer;
  int _autoCountdown = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _mode = widget.initialMode;
    if (_mode != ScanMode.qr) {
      _initCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoShutterTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      ctrl.dispose();
      _controller = null;
    } else if (state == AppLifecycleState.resumed && _mode != ScanMode.qr) {
      _initCamera();
    }
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _cameraError = true;
            _errorMessage = 'No camera available on this device. You can still import photos from Gallery.';
          });
        }
        return;
      }

      await _controller?.dispose();
      final desc = _cameras[_selectedCameraIdx % _cameras.length];
      final ctrl = CameraController(
        desc,
        _resolution,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      _controller = ctrl;
      await ctrl.initialize();
      await ctrl.setFlashMode(_flashMode);
      if (mounted) {
        setState(() {
          _cameraError = false;
          _errorMessage = '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _cameraError = true;
          _errorMessage = 'Camera permission denied or unavailable.\n$e';
        });
      }
    }
  }

  void _cycleFlash() async {
    const order = [FlashMode.auto, FlashMode.always, FlashMode.off, FlashMode.torch];
    final next = order[(order.indexOf(_flashMode) + 1) % order.length];
    setState(() => _flashMode = next);
    try {
      await _controller?.setFlashMode(next);
    } catch (_) {}
  }

  IconData get _flashIcon => switch (_flashMode) {
        FlashMode.auto => Icons.flash_auto_rounded,
        FlashMode.always => Icons.flash_on_rounded,
        FlashMode.torch => Icons.highlight_rounded,
        FlashMode.off => Icons.flash_off_rounded,
      };

  String get _flashLabel => switch (_flashMode) {
        FlashMode.auto => 'Auto',
        FlashMode.always => 'On',
        FlashMode.torch => 'Torch',
        FlashMode.off => 'Off',
      };

  void _toggleAutoShutter() {
    setState(() => _autoShutter = !_autoShutter);
    _autoShutterTimer?.cancel();
    if (_autoShutter) {
      _autoCountdown = 3;
      _autoShutterTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || !_autoShutter || _busy || _mode == ScanMode.qr) {
          return;
        }
        setState(() => _autoCountdown--);
        if (_autoCountdown <= 0) {
          _autoCountdown = 3;
          _capture();
        }
      });
    } else {
      setState(() => _autoCountdown = 0);
    }
  }

  void _cycleResolution() async {
    const presets = [
      ResolutionPreset.medium,
      ResolutionPreset.high,
      ResolutionPreset.veryHigh,
      ResolutionPreset.max,
    ];
    final next = presets[(presets.indexOf(_resolution) + 1) % presets.length];
    setState(() => _resolution = next);
    await _initCamera();
  }

  String get _resolutionLabel => switch (_resolution) {
        ResolutionPreset.medium => '480p',
        ResolutionPreset.high => '720p',
        ResolutionPreset.veryHigh => '1080p',
        ResolutionPreset.max => 'MAX',
        _ => 'HD',
      };

  Future<void> _capture() async {
    if (_busy) return;
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;

    setState(() => _busy = true);
    try {
      final shot = await ctrl.takePicture();
      final bytes = await shot.readAsBytes();
      await _handleCapturedBytes(bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFromGallery() async {
    if (_busy) return;
    final picker = ImagePicker();
    if (_mode == ScanMode.batch) {
      final files = await picker.pickMultiImage(imageQuality: 95);
      if (files.isEmpty) return;
      for (final f in files) {
        _batchCaptures.add(await f.readAsBytes());
      }
      setState(() {});
      return;
    }

    final file = await picker.pickImage(source: ImageSource.gallery, imageQuality: 95);
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final bytes = await file.readAsBytes();
      await _handleCapturedBytes(bytes);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleCapturedBytes(Uint8List bytes) async {
    switch (_mode) {
      case ScanMode.single:
        await _saveAndOpen([bytes], autoDetect: true);
      case ScanMode.batch:
        setState(() => _batchCaptures.add(bytes));
      case ScanMode.idCard:
        if (_idFrontBytes == null) {
          setState(() => _idFrontBytes = bytes);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Front captured! Now scan the BACK side of the ID.'),
                duration: Duration(seconds: 2),
              ),
            );
          }
        } else {
          final front = _idFrontBytes!;
          final stitched = await StitchService.stitchIdCardToA4(front, bytes);
          if (!mounted) return;
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (ctx) => IdCardStitchSheet(
              stitchedA4Bytes: stitched,
              onRetake: () {
                Navigator.of(ctx).pop();
                setState(() => _idFrontBytes = null);
              },
              onSave: () async {
                Navigator.of(ctx).pop();
                setState(() => _idFrontBytes = null);
                await _saveAndOpen(
                  [stitched],
                  titlePrefix: 'ID Card',
                  autoDetect: false,
                  filter: DocumentFilter.original,
                );
              },
            ),
          );
        }
      case ScanMode.book:
        if (!mounted) return;
        final pages = await Navigator.of(context).push<List<Uint8List>>(
          MaterialPageRoute(
            builder: (_) => BookSplitPreviewScreen(spreadBytes: bytes),
          ),
        );
        if (pages != null && pages.isNotEmpty) {
          await _saveAndOpen(
            pages,
            titlePrefix: 'Book',
            autoDetect: false,
            filter: DocumentFilter.magicColor,
          );
        }
      case ScanMode.qr:
        break;
    }
  }

  Future<void> _saveBatch() async {
    if (_batchCaptures.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await _saveAndOpen(
        List<Uint8List>.from(_batchCaptures),
        autoDetect: true,
      );
      _batchCaptures.clear();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveAndOpen(
    List<Uint8List> images, {
    String titlePrefix = 'Scan',
    bool autoDetect = true,
    DocumentFilter filter = DocumentFilter.magicColor,
  }) async {
    ScanDocument doc;
    if (widget.appendToDocument != null) {
      await ImportService.appendPagesToDocument(
        document: widget.appendToDocument!,
        imagesBytes: images,
        filter: filter,
        autoDetectCorners: autoDetect,
      );
      await ref.read(documentsProvider.notifier).refresh();
      if (!mounted) return;
      Navigator.of(context).pop(true);
      return;
    }

    doc = await ImportService.createDocumentFromImages(
      imagesBytes: images,
      title: ImportService.generateDefaultTitle(prefix: titlePrefix),
      folderId: widget.folderId,
      isLocked: widget.isLocked,
      filter: filter,
      autoDetectCorners: autoDetect,
    );
    await ref.read(documentsProvider.notifier).refresh();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => DocumentDetailScreen(documentId: doc.id),
      ),
    );
  }

  Future<void> _switchMode(ScanMode mode) async {
    if (mode == ScanMode.qr) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const QrScannerScreen()),
      );
      return;
    }
    setState(() {
      _mode = mode;
      if (mode != ScanMode.idCard) _idFrontBytes = null;
    });
    if (_controller == null) {
      await _initCamera();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final initialized = ctrl != null && ctrl.value.isInitialized;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            // Top Camera Control Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  _ControlChip(
                    icon: _flashIcon,
                    label: _flashLabel,
                    onTap: _cycleFlash,
                  ),
                  const SizedBox(width: 6),
                  _ControlChip(
                    icon: Icons.grid_3x3_rounded,
                    label: 'Grid',
                    active: _showGrid,
                    onTap: () => setState(() => _showGrid = !_showGrid),
                  ),
                  const SizedBox(width: 6),
                  _ControlChip(
                    icon: Icons.hd_rounded,
                    label: _resolutionLabel,
                    onTap: _cycleResolution,
                  ),
                  const SizedBox(width: 6),
                  _ControlChip(
                    icon: _autoShutter
                        ? Icons.timer_rounded
                        : Icons.touch_app_rounded,
                    label: _autoShutter ? 'Auto' : 'Man',
                    active: _autoShutter,
                    onTap: _toggleAutoShutter,
                  ),
                ],
              ),
            ),

            // Viewfinder
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_cameraError)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.videocam_off_rounded,
                              color: Colors.white54,
                              size: 56,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _errorMessage,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: _pickFromGallery,
                              icon: const Icon(Icons.photo_library_rounded),
                              label: const Text('Import from Gallery'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (initialized)
                    Center(child: CameraPreview(ctrl))
                  else
                    const Center(
                      child: CircularProgressIndicator(color: Colors.tealAccent),
                    ),

                  // 3x3 alignment grid
                  if (_showGrid && initialized)
                    const IgnorePointer(child: CustomPaint(painter: _GridPainter())),

                  // Mode-specific guide overlays
                  if (_mode == ScanMode.idCard)
                    IgnorePointer(
                      child: _IdCardOverlay(capturingBack: _idFrontBytes != null),
                    ),
                  if (_mode == ScanMode.book)
                    const IgnorePointer(child: _BookOverlay()),

                  // Auto shutter countdown badge
                  if (_autoShutter && _autoCountdown > 0 && initialized)
                    Positioned(
                      top: 16,
                      right: 16,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.tealAccent.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'Auto: ${_autoCountdown}s',
                          style: const TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),

                  // Processing overlay
                  if (_busy)
                    Container(
                      color: Colors.black54,
                      child: const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: Colors.tealAccent),
                            SizedBox(height: 12),
                            Text(
                              'Processing locally...',
                              style: TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Mode Selector Tabs
            Container(
              color: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: ScanMode.values.map((m) {
                    final selected = _mode == m;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: ChoiceChip(
                        label: Text(m.label),
                        selected: selected,
                        onSelected: (_) => _switchMode(m),
                        selectedColor: Colors.tealAccent,
                        backgroundColor: Colors.white12,
                        labelStyle: TextStyle(
                          color: selected ? Colors.black : Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                        side: BorderSide.none,
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),

            // Bottom Shutter & Batch Strip
            Container(
              color: Colors.black,
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Gallery Import button
                  IconButton.filledTonal(
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white12,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(52, 52),
                    ),
                    tooltip: 'Import from gallery',
                    onPressed: _busy ? null : _pickFromGallery,
                    icon: const Icon(Icons.photo_library_rounded),
                  ),

                  // Shutter button
                  GestureDetector(
                    onTap: _busy || !initialized ? null : _capture,
                    child: Container(
                      width: 74,
                      height: 74,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3.5),
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _busy ? Colors.grey : Colors.tealAccent,
                        ),
                        child: _mode == ScanMode.batch && _batchCaptures.isNotEmpty
                            ? Center(
                                child: Text(
                                  '${_batchCaptures.length}',
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),

                  // Batch Finish / Thumbnail Counter OR Switch Camera
                  if (_mode == ScanMode.batch && _batchCaptures.isNotEmpty)
                    GestureDetector(
                      onTap: _busy ? null : _saveBatch,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.tealAccent,
                                width: 2,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Image.memory(
                              _batchCaptures.last,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            top: -6,
                            right: -6,
                            child: Container(
                              padding: const EdgeInsets.all(5),
                              decoration: const BoxDecoration(
                                color: Colors.tealAccent,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.check_rounded,
                                size: 12,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white12,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(52, 52),
                      ),
                      tooltip: 'Switch camera',
                      onPressed: _cameras.length > 1
                          ? () {
                              _selectedCameraIdx =
                                  (_selectedCameraIdx + 1) % _cameras.length;
                              _initCamera();
                            }
                          : null,
                      icon: const Icon(Icons.cameraswitch_rounded),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ControlChip extends StatelessWidget {
  const _ControlChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: active ? Colors.tealAccent.withValues(alpha: 0.25) : Colors.white12,
          borderRadius: BorderRadius.circular(18),
          border: active ? Border.all(color: Colors.tealAccent) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? Colors.tealAccent : Colors.white),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.tealAccent : Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(size.width / 3, 0), Offset(size.width / 3, size.height), p);
    canvas.drawLine(
      Offset(size.width * 2 / 3, 0),
      Offset(size.width * 2 / 3, size.height),
      p,
    );
    canvas.drawLine(Offset(0, size.height / 3), Offset(size.width, size.height / 3), p);
    canvas.drawLine(
      Offset(0, size.height * 2 / 3),
      Offset(size.width, size.height * 2 / 3),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _IdCardOverlay extends StatelessWidget {
  const _IdCardOverlay({required this.capturingBack});
  final bool capturingBack;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                capturingBack ? 'STEP 2/2: SCAN BACK SIDE' : 'STEP 1/2: SCAN FRONT SIDE',
                style: const TextStyle(
                  color: Colors.tealAccent,
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            const SizedBox(height: 16),
            AspectRatio(
              aspectRatio: 85.6 / 54.0,
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.tealAccent, width: 2.5),
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BookOverlay extends StatelessWidget {
  const _BookOverlay();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _BookSpinePainter(),
      child: const Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.only(top: 16),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.all(Radius.circular(16)),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                'Align book spine with center line',
                style: TextStyle(color: Colors.tealAccent, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BookSpinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.tealAccent
      ..strokeWidth = 2.5;
    final x = size.width / 2;
    double y = 0;
    while (y < size.height) {
      canvas.drawLine(Offset(x, y), Offset(x, (y + 12).clamp(0, size.height)), paint);
      y += 20;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
