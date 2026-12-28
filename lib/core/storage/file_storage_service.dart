import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class FileStorageService {
  FileStorageService._();
  static final FileStorageService instance = FileStorageService._();

  Directory? _rootDir;

  Future<Directory> get rootDir async {
    if (_rootDir != null) return _rootDir!;
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'scanvault_data'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _rootDir = dir;
    return dir;
  }

  Future<Directory> _subDir(String name) async {
    final root = await rootDir;
    final dir = Directory(p.join(root.path, name));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> get originalsDir => _subDir('originals');
  Future<Directory> get processedDir => _subDir('processed');
  Future<Directory> get signaturesDir => _subDir('signatures');
  Future<Directory> get exportsDir => _subDir('exports');

  Future<String> saveOriginalBytes(String pageId, Uint8List bytes, {String ext = 'jpg'}) async {
    final dir = await originalsDir;
    final file = File(p.join(dir.path, '${pageId}_orig.$ext'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<String> saveProcessedBytes(String pageId, Uint8List bytes, {String ext = 'jpg'}) async {
    final dir = await processedDir;
    final file = File(p.join(dir.path, '${pageId}_proc.$ext'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<String> copyToOriginals(String pageId, String sourcePath) async {
    final dir = await originalsDir;
    final ext = p.extension(sourcePath).replaceFirst('.', '').toLowerCase();
    final dest = File(p.join(dir.path, '${pageId}_orig.${ext.isEmpty ? 'jpg' : ext}'));
    await File(sourcePath).copy(dest.path);
    return dest.path;
  }

  Future<String> saveSignatureBytes(String sigId, Uint8List pngBytes) async {
    final dir = await signaturesDir;
    final file = File(p.join(dir.path, '$sigId.png'));
    await file.writeAsBytes(pngBytes, flush: true);
    return file.path;
  }

  Future<String> saveExportFile(String fileName, Uint8List bytes) async {
    final dir = await exportsDir;
    final safeName = fileName.replaceAll(RegExp(r'[^\w\-. ]'), '_');
    final file = File(p.join(dir.path, safeName));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<int> fileSize(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) return await f.length();
    } catch (_) {}
    return 0;
  }

  Future<void> deleteIfExists(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<int> totalStorageBytes() async {
    int total = 0;
    final root = await rootDir;
    if (!await root.exists()) return 0;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {}
      }
    }
    return total;
  }

  String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
