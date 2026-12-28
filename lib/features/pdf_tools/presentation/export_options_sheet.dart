import 'package:material_ui/material_ui.dart';

import '../../../core/models/scan_document.dart';
import '../services/pdf_export_service.dart';

class ExportOptionsSheet extends StatefulWidget {
  const ExportOptionsSheet({super.key, required this.document});

  final ScanDocument document;

  @override
  State<ExportOptionsSheet> createState() => _ExportOptionsSheetState();
}

class _ExportOptionsSheetState extends State<ExportOptionsSheet> {
  ExportQuality _quality = ExportQuality.high;
  bool _encrypt = false;
  final _passwordCtrl = TextEditingController();
  bool _busy = false;
  String _status = '';

  @override
  void dispose() {
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _status = label;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
        });
      }
    }
  }

  String? get _effectivePassword =>
      _encrypt && _passwordCtrl.text.trim().isNotEmpty
          ? _passwordCtrl.text.trim()
          : null;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Export & Share',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const Spacer(),
                  if (_busy)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              if (_status.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  _status,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'PDF Quality / Compression',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: ExportQuality.values.map((q) {
                  return ChoiceChip(
                    label: Text(q.label),
                    selected: _quality == q,
                    onSelected: (_) => setState(() => _quality = q),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Password-Protect PDF'),
                subtitle: const Text('Encrypt locally with 128-bit RC4'),
                value: _encrypt,
                onChanged: (v) => setState(() => _encrypt = v),
              ),
              if (_encrypt) ...[
                const SizedBox(height: 6),
                TextField(
                  controller: _passwordCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'PDF Password',
                    prefixIcon: Icon(Icons.lock_rounded),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.picture_as_pdf_rounded)),
                title: const Text('Share as PDF'),
                subtitle: Text('${widget.document.pageCount} page(s) • ${_quality.label}'),
                onTap: _busy
                    ? null
                    : () => _run('Generating PDF...', () async {
                          await PdfExportService.sharePdf(
                            widget.document,
                            quality: _quality,
                            password: _effectivePassword,
                          );
                          if (context.mounted) Navigator.of(context).pop();
                        }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.save_alt_rounded)),
                title: const Text('Save PDF to Exports'),
                subtitle: const Text('Store locally in app exports folder'),
                onTap: _busy
                    ? null
                    : () => _run('Saving PDF...', () async {
                          final path = await PdfExportService.savePdfToDisk(
                            widget.document,
                            quality: _quality,
                            password: _effectivePassword,
                          );
                          if (context.mounted) {
                            Navigator.of(context).pop();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Saved: $path')),
                            );
                          }
                        }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.print_rounded)),
                title: const Text('Print Document'),
                subtitle: const Text('Open native system print sheet'),
                onTap: _busy
                    ? null
                    : () => _run('Preparing print...', () async {
                          await PdfExportService.printDocument(
                            widget.document,
                            quality: _quality,
                          );
                          if (context.mounted) Navigator.of(context).pop();
                        }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.photo_library_rounded)),
                title: const Text('Save Pages as JPG to Gallery'),
                onTap: _busy
                    ? null
                    : () => _run('Saving JPGs...', () async {
                          final count = await PdfExportService.exportPagesToGallery(
                            widget.document,
                            asPng: false,
                          );
                          if (context.mounted) {
                            Navigator.of(context).pop();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Saved $count JPG(s) to Gallery')),
                            );
                          }
                        }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.image_outlined)),
                title: const Text('Save Pages as PNG to Gallery'),
                onTap: _busy
                    ? null
                    : () => _run('Saving PNGs...', () async {
                          final count = await PdfExportService.exportPagesToGallery(
                            widget.document,
                            asPng: true,
                          );
                          if (context.mounted) {
                            Navigator.of(context).pop();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Saved $count PNG(s) to Gallery')),
                            );
                          }
                        }),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.view_day_rounded)),
                title: const Text('Export as Long Image'),
                subtitle: const Text('Stitch all pages vertically into 1 JPG'),
                onTap: _busy
                    ? null
                    : () => _run('Stitching long image...', () async {
                          await PdfExportService.exportLongImage(
                            widget.document,
                            saveToGallery: true,
                            share: true,
                          );
                          if (context.mounted) Navigator.of(context).pop();
                        }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
