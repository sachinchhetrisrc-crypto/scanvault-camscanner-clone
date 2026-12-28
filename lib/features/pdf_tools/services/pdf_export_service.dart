import 'dart:io';
import 'dart:typed_data';

import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database_helper.dart';
import '../../../core/image_processing/stitch_service.dart';
import '../../../core/models/page_setup.dart';
import '../../../core/models/scan_document.dart';
import '../../../core/models/scan_page.dart';
import '../../../core/storage/file_storage_service.dart';
import 'pdf_encryption.dart';

enum ExportQuality {
  original('Original', 2400, 95),
  high('High', 1800, 86),
  medium('Medium', 1240, 72),
  low('Low / Email', 880, 52);

  const ExportQuality(this.label, this.maxDim, this.jpegQuality);
  final String label;
  final int maxDim;
  final int jpegQuality;
}

class PdfExportService {
  PdfExportService._();

  static const _uuid = Uuid();

  /// Generates a multi-page PDF byte buffer from a [ScanDocument] honoring
  /// its [PageSetup] (A4/Letter/Legal/Business Card/Auto-Fit, orientation,
  /// margins, page numbering), selectable [ExportQuality], and optional
  /// password encryption.
  static Future<Uint8List> generatePdfBytes(
    ScanDocument document, {
    ExportQuality quality = ExportQuality.high,
    String? password,
    List<ScanPage>? customPages,
  }) async {
    final pages = customPages ?? document.pages;
    final setup = document.pageSetup;
    final pdf = pw.Document(
      title: document.title,
      creator: 'ScanVault (100% Offline)',
    );

    if (password != null && password.trim().isNotEmpty) {
      pdf.document.encryption = ScanVaultPdfEncryption(
        pdfDocument: pdf.document,
        userPassword: password.trim(),
      );
    }

    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final rawFile = File(page.processedPath);
      if (!await rawFile.exists()) continue;
      final rawBytes = await rawFile.readAsBytes();

      final compressed = _compressForExport(rawBytes, quality);
      final imgMem = pw.MemoryImage(compressed.bytes);

      final format = _resolvePageFormat(
        setup,
        compressed.width,
        compressed.height,
      );
      final marginPt = setup.marginMm * PdfPageFormat.mm;

      pdf.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.all(marginPt),
          build: (pw.Context ctx) {
            return pw.Column(
              children: [
                pw.Expanded(
                  child: pw.Center(
                    child: pw.Image(imgMem, fit: pw.BoxFit.contain),
                  ),
                ),
                if (setup.showPageNumbers) ...[
                  pw.SizedBox(height: 4),
                  pw.Align(
                    alignment: pw.Alignment.centerRight,
                    child: pw.Text(
                      'Page ${i + 1} of ${pages.length}',
                      style: const pw.TextStyle(
                        fontSize: 9,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      );
    }

    return pdf.save();
  }

  /// Saves generated PDF to the app exports directory and returns its path.
  static Future<String> savePdfToDisk(
    ScanDocument document, {
    ExportQuality quality = ExportQuality.high,
    String? password,
  }) async {
    final bytes = await generatePdfBytes(
      document,
      quality: quality,
      password: password,
    );
    final suffix = password != null && password.trim().isNotEmpty ? '_locked' : '';
    return FileStorageService.instance.saveExportFile(
      '${document.title}$suffix.pdf',
      bytes,
    );
  }

  /// Shares PDF through the native system share sheet.
  static Future<void> sharePdf(
    ScanDocument document, {
    ExportQuality quality = ExportQuality.high,
    String? password,
  }) async {
    final path = await savePdfToDisk(
      document,
      quality: quality,
      password: password,
    );
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path, mimeType: 'application/pdf')],
        subject: document.title,
      ),
    );
  }

  /// Opens the native print dialog directly via `printing`.
  static Future<void> printDocument(
    ScanDocument document, {
    ExportQuality quality = ExportQuality.high,
  }) async {
    final bytes = await generatePdfBytes(document, quality: quality);
    await Printing.layoutPdf(
      name: '${document.title}.pdf',
      onLayout: (_) async => bytes,
    );
  }

  /// Saves each page as JPG or PNG directly into the device gallery.
  static Future<int> exportPagesToGallery(
    ScanDocument document, {
    bool asPng = false,
  }) async {
    var savedCount = 0;
    for (var i = 0; i < document.pages.length; i++) {
      final f = File(document.pages[i].processedPath);
      if (!await f.exists()) continue;
      final bytes = await f.readAsBytes();
      String exportPath = f.path;
      if (asPng) {
        final decoded = img.decodeImage(bytes);
        if (decoded != null) {
          exportPath = await FileStorageService.instance.saveExportFile(
            '${document.title}_p${i + 1}.png',
            Uint8List.fromList(img.encodePng(decoded)),
          );
        }
      }
      await Gal.putImage(exportPath, album: 'ScanVault');
      savedCount++;
    }
    return savedCount;
  }

  /// Stitches all pages vertically into one Long Image and optionally saves or shares.
  static Future<String?> exportLongImage(
    ScanDocument document, {
    bool saveToGallery = false,
    bool share = false,
  }) async {
    final bytesList = <Uint8List>[];
    for (final p in document.pages) {
      final f = File(p.processedPath);
      if (await f.exists()) {
        bytesList.add(await f.readAsBytes());
      }
    }
    if (bytesList.isEmpty) return null;
    final stitched = await StitchService.stitchLongImage(bytesList);
    final path = await FileStorageService.instance.saveExportFile(
      '${document.title}_long.jpg',
      stitched,
    );
    if (saveToGallery) {
      await Gal.putImage(path, album: 'ScanVault');
    }
    if (share) {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(path, mimeType: 'image/jpeg')],
          subject: document.title,
        ),
      );
    }
    return path;
  }

  /// Merges multiple [ScanDocument]s into a single new document.
  static Future<ScanDocument> mergeDocuments(
    List<ScanDocument> docs, {
    String? newTitle,
  }) async {
    final newDocId = _uuid.v4();
    final now = DateTime.now();
    final newPages = <ScanPage>[];
    var order = 0;

    for (final doc in docs) {
      for (final page in doc.pages) {
        final newPageId = _uuid.v4();
        String newOrig = page.originalPath;
        String newProc = page.processedPath;

        if (await File(page.originalPath).exists()) {
          newOrig = await FileStorageService.instance
              .copyToOriginals(newPageId, page.originalPath);
        }
        if (await File(page.processedPath).exists()) {
          final procBytes = await File(page.processedPath).readAsBytes();
          newProc = await FileStorageService.instance
              .saveProcessedBytes(newPageId, procBytes);
        }

        newPages.add(
          page.copyWith(
            id: newPageId,
            documentId: newDocId,
            orderIndex: order++,
            originalPath: newOrig,
            processedPath: newProc,
            createdAt: now,
          ),
        );
      }
    }

    final merged = ScanDocument(
      id: newDocId,
      title: newTitle ?? 'Merged (${docs.length} docs)',
      folderId: docs.firstOrNull?.folderId,
      createdAt: now,
      updatedAt: now,
      pages: newPages,
    );
    await DatabaseHelper.instance.insertDocument(merged);
    return (await DatabaseHelper.instance.getDocumentById(newDocId)) ?? merged;
  }

  /// Splits selected 1-based page indices from [source] into a new document.
  static Future<ScanDocument> splitDocument(
    ScanDocument source,
    List<int> zeroBasedPageIndices, {
    String? newTitle,
  }) async {
    final newDocId = _uuid.v4();
    final now = DateTime.now();
    final newPages = <ScanPage>[];
    var order = 0;

    for (final idx in zeroBasedPageIndices) {
      if (idx < 0 || idx >= source.pages.length) continue;
      final page = source.pages[idx];
      final newPageId = _uuid.v4();
      final origCopy = await File(page.originalPath).exists()
          ? await FileStorageService.instance
              .copyToOriginals(newPageId, page.originalPath)
          : page.originalPath;
      final procCopy = await File(page.processedPath).exists()
          ? await FileStorageService.instance.saveProcessedBytes(
              newPageId,
              await File(page.processedPath).readAsBytes(),
            )
          : page.processedPath;
      newPages.add(
        page.copyWith(
          id: newPageId,
          documentId: newDocId,
          orderIndex: order++,
          originalPath: origCopy,
          processedPath: procCopy,
          createdAt: now,
        ),
      );
    }

    final split = ScanDocument(
      id: newDocId,
      title: newTitle ?? '${source.title} (Split)',
      folderId: source.folderId,
      createdAt: now,
      updatedAt: now,
      pages: newPages,
    );
    await DatabaseHelper.instance.insertDocument(split);
    return (await DatabaseHelper.instance.getDocumentById(newDocId)) ?? split;
  }

  /// Parses range strings like "1-3, 5, 7-9" into sorted unique 0-based indices.
  static List<int> parsePageRanges(String input, int totalPages) {
    final indices = <int>{};
    for (final part in input.split(',')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.contains('-')) {
        final bounds = trimmed.split('-');
        if (bounds.length != 2) continue;
        final start = int.tryParse(bounds[0].trim());
        final end = int.tryParse(bounds[1].trim());
        if (start == null || end == null) continue;
        final lo = start < end ? start : end;
        final hi = start < end ? end : start;
        for (var p = lo; p <= hi; p++) {
          if (p >= 1 && p <= totalPages) indices.add(p - 1);
        }
      } else {
        final single = int.tryParse(trimmed);
        if (single != null && single >= 1 && single <= totalPages) {
          indices.add(single - 1);
        }
      }
    }
    final list = indices.toList()..sort();
    return list;
  }

  static ({Uint8List bytes, int width, int height}) _compressForExport(
    Uint8List rawBytes,
    ExportQuality quality,
  ) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return (bytes: rawBytes, width: 1000, height: 1400);
    var out = decoded;
    final maxDim = decoded.width > decoded.height ? decoded.width : decoded.height;
    if (maxDim > quality.maxDim) {
      final scale = quality.maxDim / maxDim;
      out = img.copyResize(
        decoded,
        width: (decoded.width * scale).round(),
        height: (decoded.height * scale).round(),
        interpolation: img.Interpolation.linear,
      );
    }
    return (
      bytes: Uint8List.fromList(img.encodeJpg(out, quality: quality.jpegQuality)),
      width: out.width,
      height: out.height,
    );
  }

  static PdfPageFormat _resolvePageFormat(
    PageSetup setup,
    int imgW,
    int imgH,
  ) {
    if (setup.sizePreset == PageSizePreset.autoFit) {
      final wPt = 595.0;
      final hPt = wPt * (imgH / (imgW == 0 ? 1 : imgW));
      return PdfPageFormat(wPt, hPt);
    }

    PdfPageFormat base = switch (setup.sizePreset) {
      PageSizePreset.a4 => PdfPageFormat.a4,
      PageSizePreset.letter => PdfPageFormat.letter,
      PageSizePreset.legal => PdfPageFormat.legal,
      PageSizePreset.businessCard => const PdfPageFormat(
          85.6 * PdfPageFormat.mm,
          54.0 * PdfPageFormat.mm,
        ),
      PageSizePreset.autoFit => PdfPageFormat.a4,
    };

    if (setup.orientation == PageOrientation.landscape) {
      return base.landscape;
    }
    return base.portrait;
  }
}
