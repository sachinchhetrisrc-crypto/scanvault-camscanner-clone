import 'dart:convert';

import 'page_setup.dart';
import 'scan_page.dart';

class ScanDocument {
  const ScanDocument({
    required this.id,
    required this.title,
    this.folderId,
    this.tags = const [],
    this.isTrashed = false,
    this.trashedAt,
    this.isLocked = false,
    this.pageSetup = const PageSetup(),
    this.sizeBytes = 0,
    required this.createdAt,
    required this.updatedAt,
    this.pages = const [],
  });

  final String id;
  final String title;
  final String? folderId;
  final List<String> tags;
  final bool isTrashed;
  final DateTime? trashedAt;
  final bool isLocked;
  final PageSetup pageSetup;
  final int sizeBytes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;

  String? get coverPath =>
      pages.isNotEmpty ? pages.first.processedPath : null;

  int get pageCount => pages.length;

  ScanDocument copyWith({
    String? id,
    String? title,
    String? folderId,
    bool clearFolder = false,
    List<String>? tags,
    bool? isTrashed,
    DateTime? trashedAt,
    bool clearTrashedAt = false,
    bool? isLocked,
    PageSetup? pageSetup,
    int? sizeBytes,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<ScanPage>? pages,
  }) {
    return ScanDocument(
      id: id ?? this.id,
      title: title ?? this.title,
      folderId: clearFolder ? null : (folderId ?? this.folderId),
      tags: tags ?? this.tags,
      isTrashed: isTrashed ?? this.isTrashed,
      trashedAt: clearTrashedAt ? null : (trashedAt ?? this.trashedAt),
      isLocked: isLocked ?? this.isLocked,
      pageSetup: pageSetup ?? this.pageSetup,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      pages: pages ?? this.pages,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'folder_id': folderId,
        'tags': jsonEncode(tags),
        'is_trashed': isTrashed ? 1 : 0,
        'trashed_at': trashedAt?.toIso8601String(),
        'is_locked': isLocked ? 1 : 0,
        'page_setup': pageSetup.encode(),
        'size_bytes': sizeBytes,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  factory ScanDocument.fromMap(
    Map<String, Object?> map, {
    List<ScanPage> pages = const [],
  }) {
    List<String> parsedTags = const [];
    final rawTags = map['tags'] as String?;
    if (rawTags != null && rawTags.isNotEmpty) {
      try {
        parsedTags = (jsonDecode(rawTags) as List<dynamic>)
            .map((e) => e.toString())
            .toList();
      } catch (_) {}
    }
    final trashedRaw = map['trashed_at'] as String?;
    return ScanDocument(
      id: map['id']! as String,
      title: map['title']! as String,
      folderId: map['folder_id'] as String?,
      tags: parsedTags,
      isTrashed: (map['is_trashed'] as int? ?? 0) == 1,
      trashedAt: trashedRaw != null ? DateTime.tryParse(trashedRaw) : null,
      isLocked: (map['is_locked'] as int? ?? 0) == 1,
      pageSetup: PageSetup.decode(map['page_setup'] as String?),
      sizeBytes: map['size_bytes'] as int? ?? 0,
      createdAt: DateTime.parse(map['created_at']! as String),
      updatedAt: DateTime.parse(map['updated_at']! as String),
      pages: pages,
    );
  }
}
