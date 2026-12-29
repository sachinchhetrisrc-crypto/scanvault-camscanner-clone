import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import '../../../core/models/scan_document.dart';
import '../services/pdf_export_service.dart';

class PdfPreviewScreen extends StatelessWidget {
  const PdfPreviewScreen({
    super.key,
    required this.document,
    this.quality = ExportQuality.high,
    this.targetMaxBytes,
    this.password,
    this.author,
    this.subject,
    this.keywords,
  });

  final ScanDocument document;
  final ExportQuality quality;
  final int? targetMaxBytes;
  final String? password;
  final String? author;
  final String? subject;
  final String? keywords;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Preview: ${document.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: PdfPreview(
        pdfFileName: '${document.title}.pdf',
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        allowPrinting: true,
        allowSharing: true,
        build: (_) async {
          if (targetMaxBytes != null && targetMaxBytes! > 0) {
            final res = await PdfExportService.generatePdfUnderTargetSize(
              document,
              maxBytes: targetMaxBytes!,
              password: password,
              author: author,
              subject: subject,
              keywords: keywords,
            );
            return res.bytes;
          }
          return PdfExportService.generatePdfBytes(
            document,
            quality: quality,
            password: password,
            author: author,
            subject: subject,
            keywords: keywords,
          );
        },
      ),
    );
  }
}
