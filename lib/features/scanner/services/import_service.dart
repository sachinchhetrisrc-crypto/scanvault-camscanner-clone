import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database_helper.dart';
import '../../../core/image_processing/cv_engine.dart';
import '../../../core/image_processing/image_filters.dart';
import '../../../core/models/scan_document.dart';
import '../../../core/models/scan_page.dart';
import '../../../core/storage/file_storage_service.dart';

class ImportService {
  ImportService._();

  static const _uuid = Uuid();
  static final _imagePicker = ImagePicker();

  static String generateDefaultTitle({String prefix = 'Scan'}) {
    return '$prefix ${DateFormat('yyyy-MM-dd HH.mm').format(DateTime.now())}';
  }

  /// Creates a processed [ScanPage] from raw image bytes. Optionally runs
  /// classic Canny/contour corner detection and perspective warp automatically.
  static Future<ScanPage> buildPageFromBytes({
    required String documentId,
    required int orderIndex,
    required Uint8List sourceBytes,
    DocumentFilter filter = DocumentFilter.magicColor,
    bool autoDetectCorners = false,
    List<Offset>? overrideCorners,
  }) async {
    final pageId = _uuid.v4();
    final originalPath =
        await FileStorageService.instance.saveOriginalBytes(pageId, sourceBytes);

    List<Offset> corners = CvEngine.fullCorners;
    bool shouldCrop = false;
    if (overrideCorners != null && overrideCorners.length == 4) {
      corners = overrideCorners;
      shouldCrop = true;
    } else if (autoDetectCorners) {
      final detection = await ImageFilters.detectCornersDetailedInIsolate(sourceBytes);
      if (detection.found) {
        corners = detection.corners;
        shouldCrop = true;
      }
    }

    final processed = await ImageFilters.processInIsolate(
      ImageProcessRequest(
        sourceBytes: sourceBytes,
        filter: filter,
        cropCorners: shouldCrop ? corners : null,
      ),
    );
    final processedPath = await FileStorageService.instance
        .saveProcessedBytes(pageId, processed.bytes);

    return ScanPage(
      id: pageId,
      documentId: documentId,
      orderIndex: orderIndex,
      originalPath: originalPath,
      processedPath: processedPath,
      filter: filter,
      cropCorners: corners,
      width: processed.width,
      height: processed.height,
      createdAt: DateTime.now(),
    );
  }

  /// Creates a new [ScanDocument] from one or more captured/selected image bytes.
  static Future<ScanDocument> createDocumentFromImages({
    required List<Uint8List> imagesBytes,
    String? title,
    String? folderId,
    bool isLocked = false,
    DocumentFilter filter = DocumentFilter.magicColor,
    bool autoDetectCorners = false,
    List<List<Offset>?>? customCornersList,
  }) async {
    final docId = _uuid.v4();
    final now = DateTime.now();
    final pages = <ScanPage>[];
    for (var i = 0; i < imagesBytes.length; i++) {
      final override = (customCornersList != null && i < customCornersList.length)
          ? customCornersList[i]
          : null;
      final page = await buildPageFromBytes(
        documentId: docId,
        orderIndex: i,
        sourceBytes: imagesBytes[i],
        filter: filter,
        autoDetectCorners: autoDetectCorners,
        overrideCorners: override,
      );
      pages.add(page);
    }
    final doc = ScanDocument(
      id: docId,
      title: title ?? generateDefaultTitle(),
      folderId: folderId,
      isLocked: isLocked,
      createdAt: now,
      updatedAt: now,
      pages: pages,
    );
    await DatabaseHelper.instance.insertDocument(doc);
    return (await DatabaseHelper.instance.getDocumentById(docId)) ?? doc;
  }

  /// Appends pages to an existing [ScanDocument].
  static Future<void> appendPagesToDocument({
    required ScanDocument document,
    required List<Uint8List> imagesBytes,
    DocumentFilter filter = DocumentFilter.magicColor,
    bool autoDetectCorners = false,
    List<List<Offset>?>? customCornersList,
  }) async {
    var nextIndex = document.pages.length;
    for (var i = 0; i < imagesBytes.length; i++) {
      final override = (customCornersList != null && i < customCornersList.length)
          ? customCornersList[i]
          : null;
      final page = await buildPageFromBytes(
        documentId: document.id,
        orderIndex: nextIndex++,
        sourceBytes: imagesBytes[i],
        filter: filter,
        autoDetectCorners: autoDetectCorners,
        overrideCorners: override,
      );
      await DatabaseHelper.instance.insertPage(page);
    }
  }

  /// Picks multiple images from the device gallery and imports them.
  /// Returns the created [ScanDocument], or null if canceled.
  static Future<ScanDocument?> importFromGallery({
    String? folderId,
    bool isLocked = false,
    ScanDocument? appendToDocument,
  }) async {
    final files = await _imagePicker.pickMultiImage(imageQuality: 95);
    if (files.isEmpty) return null;

    final bytesList = <Uint8List>[];
    for (final xFile in files) {
      bytesList.add(await xFile.readAsBytes());
    }

    if (appendToDocument != null) {
      await appendPagesToDocument(
        document: appendToDocument,
        imagesBytes: bytesList,
        filter: DocumentFilter.original,
        autoDetectCorners: false,
      );
      return DatabaseHelper.instance.getDocumentById(appendToDocument.id);
    }

    return createDocumentFromImages(
      imagesBytes: bytesList,
      title: generateDefaultTitle(prefix: 'Import'),
      folderId: folderId,
      isLocked: isLocked,
      filter: DocumentFilter.original,
      autoDetectCorners: false,
    );
  }

  /// Imports an existing PDF file from device storage by rasterizing its pages
  /// locally via the native PDF engine exposed by `printing`.
  static Future<ScanDocument?> importPdfFile({
    String? folderId,
    bool isLocked = false,
  }) async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (picked.isEmpty) return null;

    final file = picked.first;
    final pdfBytes = await file.readAsBytes();
    final title = p.basenameWithoutExtension(file.name).isNotEmpty
        ? p.basenameWithoutExtension(file.name)
        : generateDefaultTitle(prefix: 'PDF');

    final pageImages = <Uint8List>[];
    await for (final raster in Printing.raster(pdfBytes, dpi: 150)) {
      final png = await raster.toPng();
      // Convert to high-quality JPEG for consistent storage & classic filtering
      final decoded = img.decodePng(png);
      if (decoded != null) {
        pageImages.add(Uint8List.fromList(img.encodeJpg(decoded, quality: 90)));
      } else {
        pageImages.add(png);
      }
    }

    if (pageImages.isEmpty) return null;

    return createDocumentFromImages(
      imagesBytes: pageImages,
      title: title,
      folderId: folderId,
      isLocked: isLocked,
      filter: DocumentFilter.original,
      autoDetectCorners: false,
    );
  }

  /// Helper to read image bytes safely from a file path.
  static Future<Uint8List?> readFileBytes(String path) async {
    final f = File(path);
    if (!await f.exists()) return null;
    return f.readAsBytes();
  }
}
