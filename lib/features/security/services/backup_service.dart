import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../core/database/database_helper.dart';
import '../../../core/storage/file_storage_service.dart';

class BackupResult {
  const BackupResult({
    required this.zipPath,
    required this.fileCount,
    required this.sizeBytes,
  });

  final String zipPath;
  final int fileCount;
  final int sizeBytes;
}

class BackupService {
  BackupService._();

  /// Exports the entire ScanVault library (SQLite DB + all images/signatures)
  /// as a single local `.zip` archive.
  static Future<BackupResult> createBackupZip({bool shareAfter = false}) async {
    final archive = Archive();
    int fileCount = 0;

    // 1. Add SQLite database file
    final dbPath = await DatabaseHelper.instance.dbFilePath;
    final dbFile = File(dbPath);
    if (await dbFile.exists()) {
      final dbBytes = await dbFile.readAsBytes();
      archive.addFile(ArchiveFile('database/scanvault.db', dbBytes.length, dbBytes));
      fileCount++;
    }

    // 2. Add all files in scanvault_data/ (excluding old exports to prevent recursion)
    final root = await FileStorageService.instance.rootDir;
    if (await root.exists()) {
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final rel = p.relative(entity.path, from: root.path);
        if (rel.startsWith('exports${p.separator}') || rel.endsWith('.zip')) {
          continue;
        }
        final bytes = await entity.readAsBytes();
        final entryName = 'files/${rel.replaceAll('\\', '/')}';
        archive.addFile(ArchiveFile(entryName, bytes.length, bytes));
        fileCount++;
      }
    }

    final encoded = ZipEncoder().encode(archive);
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final zipPath = await FileStorageService.instance.saveExportFile(
      'ScanVault_Backup_$stamp.zip',
      Uint8List.fromList(encoded),
    );

    if (shareAfter) {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(zipPath, mimeType: 'application/zip')],
          subject: 'ScanVault Offline Backup',
        ),
      );
    }

    return BackupResult(
      zipPath: zipPath,
      fileCount: fileCount,
      sizeBytes: encoded.length,
    );
  }

  /// Restores database and media files from a user-selected `.zip` backup.
  /// Returns the number of restored entries, or null if canceled.
  static Future<int?> restoreFromBackupZip() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    if (picked.isEmpty) return null;

    final zipBytes = await picked.first.readAsBytes();
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final root = await FileStorageService.instance.rootDir;
    final dbPath = await DatabaseHelper.instance.dbFilePath;

    // Close DB before replacing file
    await DatabaseHelper.instance.close();

    var restored = 0;
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final name = entry.name.replaceAll('\\', '/');
      // Prevent path traversal
      if (name.contains('..') || name.startsWith('/')) continue;
      final data = entry.content as List<int>;

      if (name == 'database/scanvault.db') {
        final dest = File(dbPath);
        await dest.parent.create(recursive: true);
        await dest.writeAsBytes(data, flush: true);
        restored++;
      } else if (name.startsWith('files/')) {
        final rel = name.substring('files/'.length);
        final dest = File(p.join(root.path, rel));
        await dest.parent.create(recursive: true);
        await dest.writeAsBytes(data, flush: true);
        restored++;
      }
    }

    // Reopen DB so subsequent queries see restored data
    await DatabaseHelper.instance.database;
    return restored;
  }
}
