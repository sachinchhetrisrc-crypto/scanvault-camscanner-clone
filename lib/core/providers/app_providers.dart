import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database_helper.dart';
import '../models/folder.dart';
import '../models/scan_document.dart';
import '../models/signature_item.dart';

enum LibrarySortMode {
  dateModified('Date Modified'),
  dateCreated('Date Created'),
  name('Name'),
  size('Size');

  const LibrarySortMode(this.label);
  final String label;
}

class ThemeModeNotifier extends Notifier<ThemeMode> {
  static const _prefKey = 'theme_mode';

  @override
  ThemeMode build() {
    _load();
    return ThemeMode.system;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefKey);
    if (raw == 'light') state = ThemeMode.light;
    if (raw == 'dark') state = ThemeMode.dark;
    if (raw == 'system') state = ThemeMode.system;
  }

  Future<void> setMode(ThemeMode mode) async {
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKey, mode.name);
  }
}

final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

class FoldersNotifier extends AsyncNotifier<List<Folder>> {
  @override
  Future<List<Folder>> build() async {
    return DatabaseHelper.instance.getAllFolders();
  }

  Future<void> refresh() async {
    state = AsyncData(await DatabaseHelper.instance.getAllFolders());
  }

  Future<void> addFolder(Folder folder) async {
    await DatabaseHelper.instance.insertFolder(folder);
    await refresh();
  }

  Future<void> updateFolder(Folder folder) async {
    await DatabaseHelper.instance.updateFolder(folder);
    await refresh();
  }

  Future<void> deleteFolder(String folderId) async {
    await DatabaseHelper.instance.deleteFolder(folderId);
    await refresh();
  }
}

final foldersProvider =
    AsyncNotifierProvider<FoldersNotifier, List<Folder>>(FoldersNotifier.new);

class AutoEmptyTrashNotifier extends Notifier<int> {
  static const _prefKey = 'auto_empty_trash_days'; // 0 = never

  @override
  int build() {
    _load();
    return 0;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getInt(_prefKey) ?? 0;
  }

  Future<void> setDays(int days) async {
    state = days;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefKey, days);
  }
}

final autoEmptyTrashDaysProvider =
    NotifierProvider<AutoEmptyTrashNotifier, int>(AutoEmptyTrashNotifier.new);

class DocumentsNotifier extends AsyncNotifier<List<ScanDocument>> {
  @override
  Future<List<ScanDocument>> build() async {
    final prefs = await SharedPreferences.getInstance();
    final retentionDays = prefs.getInt('auto_empty_trash_days') ?? 0;
    final docs = await DatabaseHelper.instance.getAllDocuments(includePages: true);

    if (retentionDays > 0) {
      final cutoff = DateTime.now().subtract(Duration(days: retentionDays));
      var purged = false;
      for (final d in docs) {
        if (d.isTrashed && d.trashedAt != null && d.trashedAt!.isBefore(cutoff)) {
          await DatabaseHelper.instance.permanentlyDeleteDocument(d.id);
          purged = true;
        }
      }
      if (purged) {
        return DatabaseHelper.instance.getAllDocuments(includePages: true);
      }
    }
    return docs;
  }

  Future<void> refresh() async {
    state = AsyncData(
      await DatabaseHelper.instance.getAllDocuments(includePages: true),
    );
  }

  Future<void> addDocument(ScanDocument doc) async {
    await DatabaseHelper.instance.insertDocument(doc);
    await refresh();
  }

  Future<void> updateDocument(ScanDocument doc) async {
    await DatabaseHelper.instance.updateDocument(doc);
    await refresh();
  }

  Future<void> trashDocument(String id) async {
    await DatabaseHelper.instance.trashDocument(id);
    await refresh();
  }

  Future<void> restoreDocument(String id) async {
    await DatabaseHelper.instance.restoreDocument(id);
    await refresh();
  }

  Future<void> permanentlyDelete(String id) async {
    await DatabaseHelper.instance.permanentlyDeleteDocument(id);
    await refresh();
  }

  Future<void> emptyTrash() async {
    final current = state.value ?? await DatabaseHelper.instance.getAllDocuments();
    for (final doc in current.where((d) => d.isTrashed)) {
      await DatabaseHelper.instance.permanentlyDeleteDocument(doc.id);
    }
    await refresh();
  }
}

final documentsProvider =
    AsyncNotifierProvider<DocumentsNotifier, List<ScanDocument>>(
  DocumentsNotifier.new,
);

class SignaturesNotifier extends AsyncNotifier<List<SignatureItem>> {
  @override
  Future<List<SignatureItem>> build() async {
    return DatabaseHelper.instance.getSignatures();
  }

  Future<void> refresh() async {
    state = AsyncData(await DatabaseHelper.instance.getSignatures());
  }

  Future<void> addSignature(SignatureItem sig) async {
    await DatabaseHelper.instance.insertSignature(sig);
    await refresh();
  }

  Future<void> deleteSignature(SignatureItem sig) async {
    await DatabaseHelper.instance.deleteSignature(sig);
    await refresh();
  }
}

final signaturesProvider =
    AsyncNotifierProvider<SignaturesNotifier, List<SignatureItem>>(
  SignaturesNotifier.new,
);

class GridViewNotifier extends Notifier<bool> {
  static const _prefKey = 'library_grid_view';

  @override
  bool build() {
    _load();
    return true;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool(_prefKey) ?? true;
  }

  Future<void> toggle() async {
    state = !state;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, state);
  }
}

final isGridViewProvider =
    NotifierProvider<GridViewNotifier, bool>(GridViewNotifier.new);

class SortModeNotifier extends Notifier<LibrarySortMode> {
  @override
  LibrarySortMode build() => LibrarySortMode.dateModified;

  void set(LibrarySortMode mode) => state = mode;
}

final sortModeProvider =
    NotifierProvider<SortModeNotifier, LibrarySortMode>(SortModeNotifier.new);

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String q) => state = q;
}

final searchQueryProvider =
    NotifierProvider<SearchQueryNotifier, String>(SearchQueryNotifier.new);

class ActiveFolderNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? folderId) => state = folderId;
}

final activeFolderProvider =
    NotifierProvider<ActiveFolderNotifier, String?>(ActiveFolderNotifier.new);

class ActiveTagNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? tag) => state = tag;
}

final activeTagProvider =
    NotifierProvider<ActiveTagNotifier, String?>(ActiveTagNotifier.new);
