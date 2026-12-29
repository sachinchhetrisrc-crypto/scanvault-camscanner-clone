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

class PdfCompressionResult {
  const PdfCompressionResult({
    required this.bytes,
    required this.maxDim,
    required this.jpegQuality,
    required this.reachedTarget,
  });

  final Uint8List bytes;
  final int maxDim;
  final int jpegQuality;
  final bool reachedTarget;

  int get sizeBytes => bytes.length;
}

class PdfExportService {
  PdfExportService._();

  static const _uuid = Uuid();

  /// Generates a multi-page PDF byte buffer from a [ScanDocument] honoring
  /// its [PageSetup] (A4/Letter/Legal/Business Card/Auto-Fit, orientation,
  /// margins, page numbering, 1/2/4/6-up N-Up layout, cut guides), selectable
  /// [ExportQuality], optional PDF metadata, and optional password encryption.
  static Future<Uint8List> generatePdfBytes(
    ScanDocument document, {
    ExportQuality quality = ExportQuality.high,
    int? maxDimOverride,
    int? jpegQualityOverride,
    String? password,
    String? author,
    String? subject,
    String? keywords,
    List<ScanPage>? customPages,
    List<Uint8List>? rawPageImages,
  }) async {
    final setup = document.pageSetup;
    final pdf = pw.Document(
      title: document.title,
      author: author?.trim().isNotEmpty == true ? author!.trim() : null,
      subject: subject?.trim().isNotEmpty == true ? subject!.trim() : null,
      keywords: keywords?.trim().isNotEmpty == true ? keywords!.trim() : null,
      creator: 'ScanVault (100% Offline)',
    );

    if (password != null && password.trim().isNotEmpty) {
      pdf.document.encryption = ScanVaultPdfEncryption(
        pdfDocument: pdf.document,
        userPassword: password.trim(),
      );
    }

    final effMaxDim = maxDimOverride ?? quality.maxDim;
    final effJpegQuality = jpegQualityOverride ?? quality.jpegQuality;

    final sources = <Uint8List>[];
    if (rawPageImages != null) {
      sources.addAll(rawPageImages);
    } else {
      final pages = customPages ?? document.pages;
      for (final page in pages) {
        final rawFile = File(page.processedPath);
        if (await rawFile.exists()) {
          sources.add(await rawFile.readAsBytes());
        }
      }
    }

    final compressedList = sources
        .map(
          (src) => _compressBytes(
            src,
            maxDim: effMaxDim,
            jpegQuality: effJpegQuality,
          ),
        )
        .toList();

    final nUp = setup.pagesPerSheet;
    final marginPt = setup.marginMm * PdfPageFormat.mm;
    final totalSheets =
        compressedList.isEmpty ? 0 : (compressedList.length + nUp.count - 1) ~/ nUp.count;

    if (nUp == PagesPerSheet.one) {
      for (var i = 0; i < compressedList.length; i++) {
        final compressed = compressedList[i];
        final imgMem = pw.MemoryImage(compressed.bytes);
        final format = _resolvePageFormat(
          setup,
          compressed.width,
          compressed.height,
        );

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
                        'Page ${i + 1} of ${compressedList.length}',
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
    } else {
      final cols = nUp.cols;
      final rows = nUp.rows;
      final sheetFormat = _resolvePageFormat(
        setup.sizePreset == PageSizePreset.autoFit
            ? setup.copyWith(sizePreset: PageSizePreset.a4)
            : setup,
        2100,
        2970,
      );

      for (var sheetIdx = 0; sheetIdx < totalSheets; sheetIdx++) {
        final start = sheetIdx * nUp.count;
        final end = (start + nUp.count) < compressedList.length
            ? start + nUp.count
            : compressedList.length;
        final slice = compressedList.sublist(start, end);

        pdf.addPage(
          pw.Page(
            pageFormat: sheetFormat,
            margin: pw.EdgeInsets.all(marginPt),
            build: (pw.Context ctx) {
              return pw.Column(
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      children: List.generate(rows, (r) {
                        return pw.Expanded(
                          child: pw.Row(
                            children: List.generate(cols, (c) {
                              final idx = r * cols + c;
                              final cellChild = idx < slice.length
                                  ? pw.Padding(
                                      padding: const pw.EdgeInsets.all(4),
                                      child: pw.Center(
                                        child: pw.Image(
                                          pw.MemoryImage(slice[idx].bytes),
                                          fit: pw.BoxFit.contain,
                                        ),
                                      ),
                                    )
                                  : pw.SizedBox();
                              return pw.Expanded(
                                child: pw.Container(
                                  margin: const pw.EdgeInsets.all(3),
                                  decoration: setup.showCutGuides
                                      ? pw.BoxDecoration(
                                          border: pw.Border.all(
                                            color: PdfColors.grey400,
                                            width: 0.6,
                                          ),
                                        )
                                      : null,
                                  child: cellChild,
                                ),
                              );
                            }),
                          ),
                        );
                      }),
                    ),
                  ),
                  if (setup.showPageNumbers) ...[
                    pw.SizedBox(height: 4),
                    pw.Align(
                      alignment: pw.Alignment.centerRight,
                      child: pw.Text(
                        'Sheet ${sheetIdx + 1} of $totalSheets',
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
    }

    return pdf.save();
  }

  /// Compresses a PDF locally so its total size is at or below [maxBytes]
  /// (e.g. 200 KB / 500 KB / 1 MB for government or job portals) by binary-
  /// searching JPEG quality across decreasing resolution tiers.
  static Future<PdfCompressionResult> generatePdfUnderTargetSize(
    ScanDocument document, {
    required int maxBytes,
    String? password,
    String? author,
    String? subject,
    String? keywords,
    List<ScanPage>? customPages,
    List<Uint8List>? rawPageImages,
  }) async {
    final sources = <Uint8List>[];
    if (rawPageImages != null) {
      sources.addAll(rawPageImages);
    } else {
      final pages = customPages ?? document.pages;
      for (final page in pages) {
        final rawFile = File(page.processedPath);
        if (await rawFile.exists()) {
          sources.add(await rawFile.readAsBytes());
        }
      }
    }

    const dimTiers = [2000, 1500, 1180, 920, 720, 560, 440];
    PdfCompressionResult? smallest;

    for (final dim in dimTiers) {
      // Quick check at lowest quality for this tier: if even q=24 exceeds target, step down resolution
      final lowBytes = await generatePdfBytes(
        document,
        maxDimOverride: dim,
        jpegQualityOverride: 24,
        password: password,
        author: author,
        subject: subject,
        keywords: keywords,
        rawPageImages: sources,
      );
      final lowRes = PdfCompressionResult(
        bytes: lowBytes,
        maxDim: dim,
        jpegQuality: 24,
        reachedTarget: lowBytes.length <= maxBytes,
      );
      if (smallest == null || lowRes.sizeBytes < smallest.sizeBytes) {
        smallest = lowRes;
      }
      if (lowBytes.length > maxBytes) {
        continue;
      }

      // Binary search highest quality in [24..92] that stays <= maxBytes
      var lo = 24;
      var hi = 92;
      PdfCompressionResult best = lowRes;
      while (lo <= hi) {
        final mid = (lo + hi) ~/ 2;
        final candidate = await generatePdfBytes(
          document,
          maxDimOverride: dim,
          jpegQualityOverride: mid,
          password: password,
          author: author,
          subject: subject,
          keywords: keywords,
          rawPageImages: sources,
        );
        if (candidate.length <= maxBytes) {
          best = PdfCompressionResult(
            bytes: candidate,
            maxDim: dim,
            jpegQuality: mid,
            reachedTarget: true,
          );
          lo = mid + 6;
        } else {
          hi = mid - 6;
        }
      }
      return best;
    }

    return smallest ??
        PdfCompressionResult(
          bytes: await generatePdfBytes(
            document,
            quality: ExportQuality.low,
            password: password,
            author: author,
            subject: subject,
            keywords: keywords,
            rawPageImages: sources,
          ),
          maxDim: ExportQuality.low.maxDim,
          jpegQuality: ExportQuality.low.jpegQuality,
          reachedTarget: false,
        );
  }

  /// Saves generated PDF to the app exports directory and returns its path and compression info.
  static Future<({String path, PdfCompressionResult? compression, int sizeBytes})>
      savePdfToDiskWithInfo(
    ScanDocument document, {
    ExportQuality quality = ExportQuality.high,
    int? targetMaxBytes,
    String? password,
    String? author,
    String? subject,
    String? keywords,
  }) async {
    Uint8List bytes;
    PdfCompressionResult? comp;
    if (targetMaxBytes != null && targetMaxBytes > 0) {
      comp = await generatePdfUnderTargetSize(
        document,
        maxBytes: targetMaxBytes,
        password: password,
        author: author,
        subject: subject,
        keywords: keywords,
      );
      bytes = comp.bytes;
    } else {
      bytes = await generatePdfBytes(
        document,
        quality: quality,
        password: password,
        author: author,
        subject: subject,
        keywords: keywords,
      );
    }
    final suffix = password != null && password.trim().isNotEmpty ? '_locked' : '';
    final path = await FileStorageService.instance.saveExportFile(
      '${document.title}$suffix.pdf',
      bytes,
    );
    return (path: path, compression: comp, sizeBytes: bytes.length);
  }

  /// Saves generated PDF to the app exports directory and returns its path.
  static Future<String> savePdfToDisk(
    ScanDocument document, {
    ExportQuality quality = ExportQuality.high,
    int? targetMaxBytes,
    String? password,
    String? author,
    String? subject,
    String? keywords,
  }) async {
    final res = await savePdfToDiskWithInfo(
      document,
      quality: quality,
      targetMaxBytes: targetMaxBytes,
      password: password,
      author: author,
      subject: subject,
      keywords: keywords,
    );
    return res.path;
  }

  /// Shares PDF through the native system share sheet.
  static Future<PdfCompressionResult?> sharePdf(
    ScanDocument document, {
    ExportQuality quality = ExportQuality.high,
    int? targetMaxBytes,
    String? password,
    String? author,
    String? subject,
    String? keywords,
  }) async {
    final res = await savePdfToDiskWithInfo(
      document,
      quality: quality,
      targetMaxBytes: targetMaxBytes,
      password: password,
      author: author,
      subject: subject,
      keywords: keywords,
    );
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(res.path, mimeType: 'application/pdf')],
        subject: document.title,
      ),
    );
    return res.compression;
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

  static ({Uint8List bytes, int width, int height}) _compressBytes(
    Uint8List rawBytes, {
    required int maxDim,
    required int jpegQuality,
  }) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return (bytes: rawBytes, width: 1000, height: 1400);
    var out = decoded;
    final currentMax = decoded.width > decoded.height ? decoded.width : decoded.height;
    if (currentMax > maxDim) {
      final scale = maxDim / currentMax;
      out = img.copyResize(
        decoded,
        width: (decoded.width * scale).round(),
        height: (decoded.height * scale).round(),
        interpolation: img.Interpolation.linear,
      );
    }
    return (
      bytes: Uint8List.fromList(img.encodeJpg(out, quality: jpegQuality)),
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
