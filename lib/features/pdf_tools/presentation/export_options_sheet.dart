import 'package:material_ui/material_ui.dart';

import '../../../core/models/scan_document.dart';
import '../../../core/storage/file_storage_service.dart';
import '../services/pdf_export_service.dart';
import 'pdf_preview_screen.dart';

class ExportOptionsSheet extends StatefulWidget {
  const ExportOptionsSheet({super.key, required this.document});

  final ScanDocument document;

  @override
  State<ExportOptionsSheet> createState() => _ExportOptionsSheetState();
}

class _ExportOptionsSheetState extends State<ExportOptionsSheet> {
  ExportQuality _quality = ExportQuality.high;
  int? _targetMaxBytes; // null = no limit; otherwise bytes (e.g. 200*1024)
  bool _encrypt = false;
  final _passwordCtrl = TextEditingController();
  final _authorCtrl = TextEditingController();
  final _subjectCtrl = TextEditingController();
  final _keywordsCtrl = TextEditingController();
  bool _busy = false;
  String _status = '';

  static const List<({String label, int? bytes})> _targetPresets = [
    (label: 'None', bytes: null),
    (label: '≤ 200 KB', bytes: 200 * 1024),
    (label: '≤ 500 KB', bytes: 500 * 1024),
    (label: '≤ 1 MB', bytes: 1024 * 1024),
    (label: '≤ 2 MB', bytes: 2 * 1024 * 1024),
  ];

  @override
  void dispose() {
    _passwordCtrl.dispose();
    _authorCtrl.dispose();
    _subjectCtrl.dispose();
    _keywordsCtrl.dispose();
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

  String? _opt(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();

  String get _summaryLabel {
    final nUp = widget.document.pageSetup.pagesPerSheet.label;
    if (_targetMaxBytes != null) {
      return '${widget.document.pageCount}p ($nUp) • Target ≤ ${FileStorageService.instance.formatBytes(_targetMaxBytes!)}';
    }
    return '${widget.document.pageCount}p ($nUp) • ${_quality.label}';
  }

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
                    selected: _targetMaxBytes == null && _quality == q,
                    onSelected: (_) => setState(() {
                      _quality = q;
                      _targetMaxBytes = null;
                    }),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              const Text(
                'Target File Size (Portal Compressor)',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _targetPresets.map((preset) {
                  return ChoiceChip(
                    label: Text(preset.label),
                    selected: _targetMaxBytes == preset.bytes,
                    onSelected: (_) =>
                        setState(() => _targetMaxBytes = preset.bytes),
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
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text(
                  'PDF Metadata (optional)',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                children: [
                  const SizedBox(height: 4),
                  TextField(
                    controller: _authorCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Author',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _subjectCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Subject',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _keywordsCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Keywords (comma-separated)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
              const SizedBox(height: 8),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.visibility_rounded)),
                title: const Text('Preview PDF'),
                subtitle: const Text('Inspect pages, N-Up grid & margins'),
                onTap: _busy
                    ? null
                    : () {
                        Navigator.of(context).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PdfPreviewScreen(
                              document: widget.document,
                              quality: _quality,
                              targetMaxBytes: _targetMaxBytes,
                              password: _effectivePassword,
                              author: _opt(_authorCtrl),
                              subject: _opt(_subjectCtrl),
                              keywords: _opt(_keywordsCtrl),
                            ),
                          ),
                        );
                      },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.picture_as_pdf_rounded)),
                title: const Text('Share as PDF'),
                subtitle: Text(_summaryLabel),
                onTap: _busy
                    ? null
                    : () => _run(
                          _targetMaxBytes != null
                              ? 'Compressing PDF to target size...'
                              : 'Generating PDF...',
                          () async {
                            final comp = await PdfExportService.sharePdf(
                              widget.document,
                              quality: _quality,
                              targetMaxBytes: _targetMaxBytes,
                              password: _effectivePassword,
                              author: _opt(_authorCtrl),
                              subject: _opt(_subjectCtrl),
                              keywords: _opt(_keywordsCtrl),
                            );
                            if (context.mounted) {
                              Navigator.of(context).pop();
                              if (comp != null) {
                                final sz = FileStorageService.instance
                                    .formatBytes(comp.sizeBytes);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      comp.reachedTarget
                                          ? 'Compressed to $sz (${comp.jpegQuality}% quality, ${comp.maxDim}px)'
                                          : 'Best effort: $sz (${comp.maxDim}px, min quality)',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                        ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.save_alt_rounded)),
                title: const Text('Save PDF to Exports'),
                subtitle: Text(_summaryLabel),
                onTap: _busy
                    ? null
                    : () => _run(
                          _targetMaxBytes != null
                              ? 'Compressing PDF to target size...'
                              : 'Saving PDF...',
                          () async {
                            final res =
                                await PdfExportService.savePdfToDiskWithInfo(
                              widget.document,
                              quality: _quality,
                              targetMaxBytes: _targetMaxBytes,
                              password: _effectivePassword,
                              author: _opt(_authorCtrl),
                              subject: _opt(_subjectCtrl),
                              keywords: _opt(_keywordsCtrl),
                            );
                            if (context.mounted) {
                              Navigator.of(context).pop();
                              final sz = FileStorageService.instance
                                  .formatBytes(res.sizeBytes);
                              final extra = res.compression != null
                                  ? ' (${res.compression!.jpegQuality}% q, ${res.compression!.maxDim}px)'
                                  : '';
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Saved $sz$extra')),
                              );
                            }
                          },
                        ),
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
