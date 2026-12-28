import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/folder.dart';
import '../models/qr_history_item.dart';
import '../models/scan_document.dart';
import '../models/scan_page.dart';
import '../models/signature_item.dart';
import '../storage/file_storage_service.dart';

class DatabaseHelper {
  DatabaseHelper._();
  static final DatabaseHelper instance = DatabaseHelper._();

  static const _dbName = 'scanvault.db';
  static const _dbVersion = 1;

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, _dbName);
    _db = await openDatabase(
      path,
      version: _dbVersion,
      onCreate: _onCreate,
    );
    return _db!;
  }

  Future<String> get dbFilePath async {
    final dbPath = await getDatabasesPath();
    return p.join(dbPath, _dbName);
  }

  Future<void> close() async {
    if (_db != null) {
      await _db!.close();
      _db = null;
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE folders (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        parent_id TEXT,
        is_locked INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE documents (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        folder_id TEXT,
        tags TEXT NOT NULL DEFAULT '[]',
        is_trashed INTEGER NOT NULL DEFAULT 0,
        trashed_at TEXT,
        is_locked INTEGER NOT NULL DEFAULT 0,
        page_setup TEXT,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE pages (
        id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL,
        order_index INTEGER NOT NULL DEFAULT 0,
        original_path TEXT NOT NULL,
        processed_path TEXT NOT NULL,
        filter TEXT NOT NULL DEFAULT 'magicColor',
        brightness REAL NOT NULL DEFAULT 0.0,
        contrast REAL NOT NULL DEFAULT 0.0,
        sharpness REAL NOT NULL DEFAULT 0.0,
        rotation_quarter INTEGER NOT NULL DEFAULT 0,
        deskew_degrees REAL NOT NULL DEFAULT 0.0,
        crop_corners TEXT,
        annotations TEXT,
        watermark TEXT,
        width INTEGER NOT NULL DEFAULT 0,
        height INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE signatures (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        png_path TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE qr_history (
        id TEXT PRIMARY KEY,
        raw_value TEXT NOT NULL,
        format TEXT NOT NULL,
        type TEXT NOT NULL,
        scanned_at TEXT NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_pages_doc ON pages (document_id, order_index)',
    );
    await db.execute('CREATE INDEX idx_docs_folder ON documents (folder_id)');
  }

  // -------------------- FOLDERS --------------------

  Future<List<Folder>> getAllFolders() async {
    final db = await database;
    final rows = await db.query('folders', orderBy: 'name ASC');
    return rows.map(Folder.fromMap).toList();
  }

  Future<void> insertFolder(Folder folder) async {
    final db = await database;
    await db.insert(
      'folders',
      folder.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateFolder(Folder folder) async {
    final db = await database;
    await db.update(
      'folders',
      folder.toMap(),
      where: 'id = ?',
      whereArgs: [folder.id],
    );
  }

  Future<void> deleteFolder(String folderId) async {
    final db = await database;
    // Unfile child documents and subfolders to root rather than losing data
    await db.update(
      'documents',
      {'folder_id': null},
      where: 'folder_id = ?',
      whereArgs: [folderId],
    );
    await db.update(
      'folders',
      {'parent_id': null},
      where: 'parent_id = ?',
      whereArgs: [folderId],
    );
    await db.delete('folders', where: 'id = ?', whereArgs: [folderId]);
  }

  // -------------------- DOCUMENTS & PAGES --------------------

  Future<List<ScanDocument>> getAllDocuments({bool includePages = true}) async {
    final db = await database;
    final docRows = await db.query('documents', orderBy: 'updated_at DESC');
    if (!includePages) {
      return docRows.map(ScanDocument.fromMap).toList();
    }
    final pageRows = await db.query('pages', orderBy: 'order_index ASC');
    final pagesByDoc = <String, List<ScanPage>>{};
    for (final row in pageRows) {
      final page = ScanPage.fromMap(row);
      pagesByDoc.putIfAbsent(page.documentId, () => []).add(page);
    }
    return docRows
        .map(
          (row) => ScanDocument.fromMap(
            row,
            pages: pagesByDoc[row['id']! as String] ?? const [],
          ),
        )
        .toList();
  }

  Future<ScanDocument?> getDocumentById(String id) async {
    final db = await database;
    final rows = await db.query(
      'documents',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final pageRows = await db.query(
      'pages',
      where: 'document_id = ?',
      whereArgs: [id],
      orderBy: 'order_index ASC',
    );
    final pages = pageRows.map(ScanPage.fromMap).toList();
    return ScanDocument.fromMap(rows.first, pages: pages);
  }

  Future<void> insertDocument(ScanDocument doc) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert(
        'documents',
        doc.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      for (final page in doc.pages) {
        await txn.insert(
          'pages',
          page.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    await recalculateDocumentSize(doc.id);
  }

  Future<void> updateDocument(ScanDocument doc) async {
    final db = await database;
    await db.update(
      'documents',
      doc.toMap(),
      where: 'id = ?',
      whereArgs: [doc.id],
    );
  }

  Future<void> insertPage(ScanPage page) async {
    final db = await database;
    await db.insert(
      'pages',
      page.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await db.update(
      'documents',
      {'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [page.documentId],
    );
    await recalculateDocumentSize(page.documentId);
  }

  Future<void> updatePage(ScanPage page) async {
    final db = await database;
    await db.update(
      'pages',
      page.toMap(),
      where: 'id = ?',
      whereArgs: [page.id],
    );
    await db.update(
      'documents',
      {'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [page.documentId],
    );
    await recalculateDocumentSize(page.documentId);
  }

  Future<void> reorderPages(String documentId, List<ScanPage> orderedPages) async {
    final db = await database;
    await db.transaction((txn) async {
      for (var i = 0; i < orderedPages.length; i++) {
        await txn.update(
          'pages',
          {'order_index': i},
          where: 'id = ?',
          whereArgs: [orderedPages[i].id],
        );
      }
      await txn.update(
        'documents',
        {'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [documentId],
      );
    });
  }

  Future<void> deletePage(ScanPage page) async {
    final db = await database;
    await db.delete('pages', where: 'id = ?', whereArgs: [page.id]);
    await FileStorageService.instance.deleteIfExists(page.originalPath);
    await FileStorageService.instance.deleteIfExists(page.processedPath);
    final remaining = await db.query(
      'pages',
      where: 'document_id = ?',
      whereArgs: [page.documentId],
      orderBy: 'order_index ASC',
    );
    for (var i = 0; i < remaining.length; i++) {
      await db.update(
        'pages',
        {'order_index': i},
        where: 'id = ?',
        whereArgs: [remaining[i]['id']],
      );
    }
    await db.update(
      'documents',
      {'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [page.documentId],
    );
    await recalculateDocumentSize(page.documentId);
  }

  Future<void> trashDocument(String documentId) async {
    final db = await database;
    await db.update(
      'documents',
      {
        'is_trashed': 1,
        'trashed_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  Future<void> restoreDocument(String documentId) async {
    final db = await database;
    await db.update(
      'documents',
      {
        'is_trashed': 0,
        'trashed_at': null,
      },
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  Future<void> permanentlyDeleteDocument(String documentId) async {
    final doc = await getDocumentById(documentId);
    final db = await database;
    await db.delete('pages', where: 'document_id = ?', whereArgs: [documentId]);
    await db.delete('documents', where: 'id = ?', whereArgs: [documentId]);
    if (doc != null) {
      for (final page in doc.pages) {
        await FileStorageService.instance.deleteIfExists(page.originalPath);
        await FileStorageService.instance.deleteIfExists(page.processedPath);
      }
    }
  }

  Future<void> recalculateDocumentSize(String documentId) async {
    final db = await database;
    final pageRows = await db.query(
      'pages',
      where: 'document_id = ?',
      whereArgs: [documentId],
    );
    int total = 0;
    for (final row in pageRows) {
      final orig = row['original_path'] as String?;
      final proc = row['processed_path'] as String?;
      if (orig != null) total += await FileStorageService.instance.fileSize(orig);
      if (proc != null && proc != orig) {
        total += await FileStorageService.instance.fileSize(proc);
      }
    }
    await db.update(
      'documents',
      {'size_bytes': total},
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  // -------------------- SIGNATURES --------------------

  Future<List<SignatureItem>> getSignatures() async {
    final db = await database;
    final rows = await db.query('signatures', orderBy: 'created_at DESC');
    return rows.map(SignatureItem.fromMap).toList();
  }

  Future<void> insertSignature(SignatureItem sig) async {
    final db = await database;
    await db.insert(
      'signatures',
      sig.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSignature(SignatureItem sig) async {
    final db = await database;
    await db.delete('signatures', where: 'id = ?', whereArgs: [sig.id]);
    await FileStorageService.instance.deleteIfExists(sig.pngPath);
  }

  // -------------------- QR HISTORY --------------------

  Future<List<QrHistoryItem>> getQrHistory() async {
    final db = await database;
    final rows = await db.query('qr_history', orderBy: 'scanned_at DESC', limit: 100);
    return rows.map(QrHistoryItem.fromMap).toList();
  }

  Future<void> insertQrHistory(QrHistoryItem item) async {
    final db = await database;
    await db.insert(
      'qr_history',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> clearQrHistory() async {
    final db = await database;
    await db.delete('qr_history');
  }
}
