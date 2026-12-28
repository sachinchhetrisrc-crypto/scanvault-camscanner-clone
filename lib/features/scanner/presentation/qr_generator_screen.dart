import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:gal/gal.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/storage/file_storage_service.dart';

class QrGeneratorScreen extends StatefulWidget {
  const QrGeneratorScreen({super.key});

  @override
  State<QrGeneratorScreen> createState() => _QrGeneratorScreenState();
}

class _QrGeneratorScreenState extends State<QrGeneratorScreen> {
  final _textCtrl = TextEditingController(text: 'https://scanvault.local');
  final _wifiSsidCtrl = TextEditingController();
  final _wifiPassCtrl = TextEditingController();
  final _contactNameCtrl = TextEditingController();
  final _contactPhoneCtrl = TextEditingController();
  final _qrKey = GlobalKey();

  String _mode = 'text'; // text, url, wifi, contact
  bool _saving = false;

  @override
  void dispose() {
    _textCtrl.dispose();
    _wifiSsidCtrl.dispose();
    _wifiPassCtrl.dispose();
    _contactNameCtrl.dispose();
    _contactPhoneCtrl.dispose();
    super.dispose();
  }

  String get _payload {
    switch (_mode) {
      case 'wifi':
        return 'WIFI:T:WPA;S:${_wifiSsidCtrl.text};P:${_wifiPassCtrl.text};;';
      case 'contact':
        return 'BEGIN:VCARD\nVERSION:3.0\nFN:${_contactNameCtrl.text}\nTEL:${_contactPhoneCtrl.text}\nEND:VCARD';
      default:
        return _textCtrl.text.trim().isEmpty ? 'ScanVault' : _textCtrl.text.trim();
    }
  }

  Future<String?> _captureQrPngPath() async {
    final boundary =
        _qrKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final img = await boundary.toImage(pixelRatio: 3.0);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return null;
    final bytes = data.buffer.asUint8List();
    return FileStorageService.instance.saveExportFile(
      'scanvault_qr_${DateTime.now().millisecondsSinceEpoch}.png',
      bytes,
    );
  }

  Future<void> _saveToGallery() async {
    setState(() => _saving = true);
    try {
      final path = await _captureQrPngPath();
      if (path != null) {
        await Gal.putImage(path);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('QR Code saved to gallery')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _shareQr() async {
    final path = await _captureQrPngPath();
    if (path != null) {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(path)], text: _payload),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('QR Code Generator')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'text', label: Text('Text')),
              ButtonSegment(value: 'url', label: Text('URL')),
              ButtonSegment(value: 'wifi', label: Text('Wi-Fi')),
              ButtonSegment(value: 'contact', label: Text('Contact')),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          const SizedBox(height: 20),
          if (_mode == 'text' || _mode == 'url')
            TextField(
              controller: _textCtrl,
              maxLines: _mode == 'text' ? 3 : 1,
              decoration: InputDecoration(
                labelText: _mode == 'url' ? 'Website URL' : 'Text Content',
                hintText: _mode == 'url' ? 'https://example.com' : 'Enter text...',
              ),
              onChanged: (_) => setState(() {}),
            )
          else if (_mode == 'wifi') ...[
            TextField(
              controller: _wifiSsidCtrl,
              decoration: const InputDecoration(labelText: 'Wi-Fi Network (SSID)'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _wifiPassCtrl,
              decoration: const InputDecoration(labelText: 'Password (WPA/WPA2)'),
              onChanged: (_) => setState(() {}),
            ),
          ] else ...[
            TextField(
              controller: _contactNameCtrl,
              decoration: const InputDecoration(labelText: 'Full Name'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _contactPhoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone Number'),
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: 28),
          Center(
            child: RepaintBoundary(
              key: _qrKey,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: QrImageView(
                  data: _payload,
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _saving ? null : _saveToGallery,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Save PNG'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _shareQr,
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
