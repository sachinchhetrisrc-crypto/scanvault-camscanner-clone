import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../core/database/database_helper.dart';
import '../../../core/storage/file_storage_service.dart';
import 'backup_crypto.dart';

class BackupResult {
  const BackupResult({
    required this.zipPath,
    required this.fileCount,
    required this.sizeBytes,
    required this.encrypted,
  });

  final String zipPath;
  final int fileCount;
  final int sizeBytes;
  final bool encrypted;
}

class BackupService {
  BackupService._();

  /// Exports the entire ScanVault library (SQLite DB + all images/signatures)
  /// as a local `.zip` archive, OR as an AES-256-GCM encrypted `.svbak` file
  /// when [password] is supplied.
  static Future<BackupResult> createBackupZip({
    bool shareAfter = false,
    String? password,
  }) async {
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
        if (rel.startsWith('exports${p.separator}') ||
            rel.endsWith('.zip') ||
            rel.endsWith('.svbak')) {
          continue;
        }
        final bytes = await entity.readAsBytes();
        final entryName = 'files/${rel.replaceAll('\\', '/')}';
        archive.addFile(ArchiveFile(entryName, bytes.length, bytes));
        fileCount++;
      }
    }

    final zipRaw = Uint8List.fromList(ZipEncoder().encode(archive));
    final trimmedPass = password?.trim() ?? '';
    final isEncrypted = trimmedPass.isNotEmpty;

    final Uint8List outputBytes = isEncrypted
        ? await Isolate.run(() => BackupCrypto.encrypt(zipRaw, trimmedPass))
        : zipRaw;

    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final ext = isEncrypted ? 'svbak' : 'zip';
    final filePath = await FileStorageService.instance.saveExportFile(
      'ScanVault_Backup_$stamp.$ext',
      outputBytes,
    );

    if (shareAfter) {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(
              filePath,
              mimeType: isEncrypted
                  ? 'application/octet-stream'
                  : 'application/zip',
            ),
          ],
          subject: isEncrypted
              ? 'ScanVault Encrypted Backup (.svbak)'
              : 'ScanVault Offline Backup (.zip)',
        ),
      );
    }

    return BackupResult(
      zipPath: filePath,
      fileCount: fileCount,
      sizeBytes: outputBytes.length,
      encrypted: isEncrypted,
    );
  }

  /// Restores database and media files from a user-selected `.zip` or
  /// AES-256-GCM encrypted `.svbak` backup. If the archive is encrypted,
  /// [requestPassword] is called to prompt the user for the passphrase.
  static Future<int?> restoreFromBackupZip({
    Future<String?> Function()? requestPassword,
  }) async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip', 'svbak'],
    );
    if (picked.isEmpty) return null;

    var zipBytes = await picked.first.readAsBytes();
    if (BackupCrypto.isEncrypted(zipBytes)) {
      final pass = await requestPassword?.call();
      if (pass == null || pass.isEmpty) return null;
      final encryptedEnvelope = zipBytes;
      zipBytes = await Isolate.run(
        () => BackupCrypto.decrypt(encryptedEnvelope, pass),
      );
    }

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
