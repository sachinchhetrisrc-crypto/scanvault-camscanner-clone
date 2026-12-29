import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/scan_document.dart';
import '../../../core/models/scan_page.dart';
import '../../../core/providers/app_providers.dart';
import '../../editor/presentation/document_detail_screen.dart';
import '../../editor/presentation/signature_pad_screen.dart';
import '../../editor/services/template_page_service.dart';
import '../../scanner/presentation/qr_generator_screen.dart';
import '../../scanner/presentation/qr_scanner_screen.dart';
import '../../scanner/presentation/scanner_screen.dart';
import '../../scanner/services/import_service.dart';
import 'export_options_sheet.dart';
import 'merge_pdf_screen.dart';
import 'split_pdf_screen.dart';

class PdfToolsScreen extends ConsumerWidget {
  const PdfToolsScreen({super.key});

  Future<ScanDocument?> _pickDocument(BuildContext context, WidgetRef ref) async {
    final docs = (ref.read(documentsProvider).value ?? const [])
        .where((d) => !d.isTrashed && !d.isLocked && d.pageCount > 0)
        .toList();
    if (docs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No documents yet. Scan or import one first.')),
      );
      return null;
    }
    return showModalBottomSheet<ScanDocument>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(12),
          children: [
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                'Choose Document',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            ...docs.map(
              (d) => ListTile(
                leading: const CircleAvatar(child: Icon(Icons.description_rounded)),
                title: Text(d.title),
                subtitle: Text('${d.pageCount} page(s)'),
                onTap: () => Navigator.of(ctx).pop(d),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tools = [
      _ToolCardData(
        title: 'Merge PDFs',
        subtitle: 'Combine multiple docs into one',
        icon: Icons.merge_type_rounded,
        color: const Color(0xFF00897B),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const MergePdfScreen()),
        ),
      ),
      _ToolCardData(
        title: 'Split PDF',
        subtitle: 'Extract page ranges to new doc',
        icon: Icons.call_split_rounded,
        color: const Color(0xFF1E88E5),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SplitPdfScreen()),
        ),
      ),
      _ToolCardData(
        title: 'Protect PDF',
        subtitle: 'Encrypt with 128-bit password',
        icon: Icons.enhanced_encryption_rounded,
        color: const Color(0xFF8E24AA),
        onTap: () async {
          final doc = await _pickDocument(context, ref);
          if (doc != null && context.mounted) {
            showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => ExportOptionsSheet(document: doc),
            );
          }
        },
      ),
      _ToolCardData(
        title: 'Import PDF',
        subtitle: 'Bring existing PDFs offline',
        icon: Icons.upload_file_rounded,
        color: const Color(0xFFFB8C00),
        onTap: () async {
          final imported = await ImportService.importPdfFile();
          if (imported != null) {
            await ref.read(documentsProvider.notifier).refresh();
            if (context.mounted) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DocumentDetailScreen(documentId: imported.id),
                ),
              );
            }
          }
        },
      ),
      _ToolCardData(
        title: 'ID Card Mode',
        subtitle: 'Stitch front & back onto A4',
        icon: Icons.badge_rounded,
        color: const Color(0xFF00ACC1),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const ScannerScreen(initialMode: ScanMode.idCard),
          ),
        ),
      ),
      _ToolCardData(
        title: 'Book Mode',
        subtitle: 'Split 2-page spread cleanly',
        icon: Icons.menu_book_rounded,
        color: const Color(0xFF43A047),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const ScannerScreen(initialMode: ScanMode.book),
          ),
        ),
      ),
      _ToolCardData(
        title: 'QR Scanner',
        subtitle: 'URL, Wi-Fi, Contact & Barcodes',
        icon: Icons.qr_code_scanner_rounded,
        color: const Color(0xFF3949AB),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const QrScannerScreen()),
        ),
      ),
      _ToolCardData(
        title: 'QR Generator',
        subtitle: 'Create offline QR codes as PNG',
        icon: Icons.qr_code_2_rounded,
        color: const Color(0xFF5E35B1),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const QrGeneratorScreen()),
        ),
      ),
      _ToolCardData(
        title: 'E-Signatures',
        subtitle: 'Manage reusable local signatures',
        icon: Icons.draw_rounded,
        color: const Color(0xFFE53935),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SignaturePadScreen()),
        ),
      ),
      _ToolCardData(
        title: 'Import Gallery',
        subtitle: 'Multi-select photos to scan',
        icon: Icons.photo_library_rounded,
        color: const Color(0xFF546E7A),
        onTap: () async {
          final doc = await ImportService.importFromGallery();
          if (doc != null) {
            await ref.read(documentsProvider.notifier).refresh();
            if (context.mounted) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DocumentDetailScreen(documentId: doc.id),
                ),
              );
            }
          }
        },
      ),
      _ToolCardData(
        title: 'Note Templates',
        subtitle: 'Blank, Ruled, Grid & Dotted A4',
        icon: Icons.note_add_rounded,
        color: const Color(0xFF00838F),
        onTap: () async {
          final tpl = await showModalBottomSheet<NoteTemplate>(
            context: context,
            builder: (tCtx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'New Printable Note Page',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  ...NoteTemplate.values.map(
                    (t) => ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(t.label),
                      subtitle: Text(t.description),
                      onTap: () => Navigator.of(tCtx).pop(t),
                    ),
                  ),
                ],
              ),
            ),
          );
          if (tpl != null) {
            final bytes = await TemplatePageService.generatePageBytes(tpl);
            final doc = await ImportService.createDocumentFromImages(
              imagesBytes: [bytes],
              title: ImportService.generateDefaultTitle(prefix: '${tpl.label} Note'),
              filter: DocumentFilter.original,
              autoDetectCorners: false,
            );
            await ref.read(documentsProvider.notifier).refresh();
            if (context.mounted) {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DocumentDetailScreen(documentId: doc.id),
                ),
              );
            }
          }
        },
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('PDF & Scan Tools')),
      body: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 1.18,
        ),
        itemCount: tools.length,
        itemBuilder: (_, i) {
          final t = tools[i];
          return Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: t.onTap,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: t.color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(t.icon, color: t.color, size: 24),
                    ),
                    const Spacer(),
                    Text(
                      t.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      t.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.grey.shade600,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ToolCardData {
  const _ToolCardData({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
}
