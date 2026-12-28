import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database_helper.dart';
import '../../../core/models/folder.dart';
import '../../../core/models/scan_document.dart';
import '../../../core/models/scan_page.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/storage/file_storage_service.dart';
import '../../editor/presentation/document_detail_screen.dart';
import '../../pdf_tools/presentation/export_options_sheet.dart';
import '../../pdf_tools/presentation/merge_pdf_screen.dart';
import '../../pdf_tools/services/pdf_export_service.dart';
import '../../scanner/presentation/scanner_screen.dart';
import '../../scanner/services/import_service.dart';
import 'folders_dialog.dart';
import 'trash_screen.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final Set<String> _selectedIds = {};
  final _searchCtrl = TextEditingController();
  bool _showSearch = false;

  bool get _inSelectionMode => _selectedIds.isNotEmpty;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toggleSelect(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _batchMove(List<ScanDocument> selected, List<Folder> folders) async {
    final target = await showPickFolderDialog(context, folders);
    if (target == null) return;
    final clear = target == '__ROOT__';
    for (final d in selected) {
      await ref.read(documentsProvider.notifier).updateDocument(
            clear
                ? d.copyWith(clearFolder: true, updatedAt: DateTime.now())
                : d.copyWith(folderId: target, updatedAt: DateTime.now()),
          );
    }
    setState(_selectedIds.clear);
  }

  Future<void> _batchCopy(List<ScanDocument> selected) async {
    const uuid = Uuid();
    final now = DateTime.now();
    for (final d in selected) {
      final newDocId = uuid.v4();
      final copiedPages = <ScanPage>[];
      for (final p in d.pages) {
        final newPageId = uuid.v4();
        final origCopy = File(p.originalPath).existsSync()
            ? await FileStorageService.instance.copyToOriginals(newPageId, p.originalPath)
            : p.originalPath;
        final procCopy = File(p.processedPath).existsSync()
            ? await FileStorageService.instance.saveProcessedBytes(
                newPageId,
                await File(p.processedPath).readAsBytes(),
              )
            : p.processedPath;
        copiedPages.add(
          p.copyWith(
            id: newPageId,
            documentId: newDocId,
            originalPath: origCopy,
            processedPath: procCopy,
            createdAt: now,
          ),
        );
      }
      await DatabaseHelper.instance.insertDocument(
        d.copyWith(
          id: newDocId,
          title: '${d.title} (Copy)',
          createdAt: now,
          updatedAt: now,
          pages: copiedPages,
        ),
      );
    }
    await ref.read(documentsProvider.notifier).refresh();
    setState(_selectedIds.clear);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Duplicated ${selected.length} document(s)')),
      );
    }
  }

  Future<void> _batchMerge(List<ScanDocument> selected) async {
    if (selected.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least 2 documents to merge')),
      );
      return;
    }
    setState(_selectedIds.clear);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MergePdfScreen(preselected: selected),
      ),
    );
  }

  Future<void> _batchTrash(List<ScanDocument> selected) async {
    for (final d in selected) {
      await ref.read(documentsProvider.notifier).trashDocument(d.id);
    }
    setState(_selectedIds.clear);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Moved ${selected.length} document(s) to Trash')),
      );
    }
  }

  Future<void> _batchShare(List<ScanDocument> selected) async {
    if (selected.length == 1) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => ExportOptionsSheet(document: selected.first),
      );
      return;
    }
    // Merge temporarily into a shareable PDF or share first doc
    final merged = await PdfExportService.mergeDocuments(
      selected,
      newTitle: 'Shared_${selected.length}_Docs',
    );
    await PdfExportService.sharePdf(merged);
    await DatabaseHelper.instance.permanentlyDeleteDocument(merged.id);
    setState(_selectedIds.clear);
  }

  @override
  Widget build(BuildContext context) {
    final docsAsync = ref.watch(documentsProvider);
    final foldersAsync = ref.watch(foldersProvider);
    final isGrid = ref.watch(isGridViewProvider);
    final sortMode = ref.watch(sortModeProvider);
    final query = ref.watch(searchQueryProvider).trim().toLowerCase();
    final activeFolderId = ref.watch(activeFolderProvider);
    final activeTag = ref.watch(activeTagProvider);

    final allFolders = foldersAsync.value ?? const <Folder>[];
    final allDocs = (docsAsync.value ?? const <ScanDocument>[])
        .where((d) => !d.isTrashed && !d.isLocked)
        .toList();

    final activeFolder = activeFolderId != null
        ? allFolders.where((f) => f.id == activeFolderId).firstOrNull
        : null;

    final visibleSubfolders = allFolders
        .where((f) => !f.isLocked && f.parentId == activeFolderId)
        .toList();

    // Collect unique tags across library
    final allTags = <String>{
      for (final d in allDocs) ...d.tags,
    }.toList()
      ..sort();

    // Filter documents
    final filtered = allDocs.where((d) {
      if (query.isEmpty) {
        if (d.folderId != activeFolderId) return false;
      } else {
        final nameHit = d.title.toLowerCase().contains(query);
        final tagHit = d.tags.any((t) => t.toLowerCase().contains(query));
        if (!nameHit && !tagHit) return false;
      }
      if (activeTag != null && !d.tags.contains(activeTag)) return false;
      return true;
    }).toList();

    // Sort documents
    filtered.sort((a, b) => switch (sortMode) {
          LibrarySortMode.dateModified => b.updatedAt.compareTo(a.updatedAt),
          LibrarySortMode.dateCreated => b.createdAt.compareTo(a.createdAt),
          LibrarySortMode.name => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          LibrarySortMode.size => b.sizeBytes.compareTo(a.sizeBytes),
        });

    final selectedDocs = allDocs.where((d) => _selectedIds.contains(d.id)).toList();

    return Scaffold(
      appBar: _inSelectionMode
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(_selectedIds.clear),
              ),
              title: Text('${_selectedIds.length} selected'),
              actions: [
                IconButton(
                  tooltip: 'Select All',
                  icon: const Icon(Icons.select_all_rounded),
                  onPressed: () => setState(() {
                    _selectedIds.addAll(filtered.map((d) => d.id));
                  }),
                ),
              ],
            )
          : AppBar(
              leading: activeFolder != null
                  ? IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: () => ref
                          .read(activeFolderProvider.notifier)
                          .set(activeFolder.parentId),
                    )
                  : null,
              title: _showSearch
                  ? TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'Search name or tag...',
                        border: InputBorder.none,
                        filled: false,
                      ),
                      onChanged: (v) => ref.read(searchQueryProvider.notifier).set(v),
                    )
                  : Text(activeFolder?.name ?? 'ScanVault'),
              actions: [
                IconButton(
                  tooltip: _showSearch ? 'Close Search' : 'Search',
                  icon: Icon(_showSearch ? Icons.close_rounded : Icons.search_rounded),
                  onPressed: () {
                    setState(() => _showSearch = !_showSearch);
                    if (!_showSearch) {
                      _searchCtrl.clear();
                      ref.read(searchQueryProvider.notifier).set('');
                    }
                  },
                ),
                IconButton(
                  tooltip: isGrid ? 'List View' : 'Grid View',
                  icon: Icon(isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded),
                  onPressed: () => ref.read(isGridViewProvider.notifier).toggle(),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (v) async {
                    if (v.startsWith('sort:')) {
                      final name = v.substring(5);
                      final mode = LibrarySortMode.values.firstWhere((m) => m.name == name);
                      ref.read(sortModeProvider.notifier).set(mode);
                    } else if (v == 'new_folder') {
                      await showCreateOrRenameFolderDialog(
                        context,
                        ref,
                        parentId: activeFolderId,
                      );
                    } else if (v == 'import_gallery') {
                      final doc = await ImportService.importFromGallery(
                        folderId: activeFolderId,
                      );
                      if (doc != null) {
                        await ref.read(documentsProvider.notifier).refresh();
                        if (context.mounted) {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => DocumentDetailScreen(documentId: doc.id),
                            ),
                          );
                        }
                      }
                    } else if (v == 'import_pdf') {
                      final doc = await ImportService.importPdfFile(
                        folderId: activeFolderId,
                      );
                      if (doc != null) {
                        await ref.read(documentsProvider.notifier).refresh();
                        if (context.mounted) {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => DocumentDetailScreen(documentId: doc.id),
                            ),
                          );
                        }
                      }
                    } else if (v == 'trash') {
                      await Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const TrashScreen()),
                      );
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'new_folder',
                      child: Text('New Folder / Subfolder'),
                    ),
                    const PopupMenuItem(
                      value: 'import_gallery',
                      child: Text('Import Images'),
                    ),
                    const PopupMenuItem(
                      value: 'import_pdf',
                      child: Text('Import PDF'),
                    ),
                    const PopupMenuItem(
                      value: 'trash',
                      child: Text('Trash / Recycle Bin'),
                    ),
                    const PopupMenuDivider(),
                    ...LibrarySortMode.values.map(
                      (m) => CheckedPopupMenuItem(
                        value: 'sort:${m.name}',
                        checked: sortMode == m,
                        child: Text('Sort: ${m.label}'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
      body: RefreshIndicator(
        onRefresh: () async {
          await ref.read(foldersProvider.notifier).refresh();
          await ref.read(documentsProvider.notifier).refresh();
        },
        child: CustomScrollView(
          slivers: [
            // Tag Filter Chips
            if (allTags.isNotEmpty)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    children: [
                      FilterChip(
                        label: const Text('All'),
                        selected: activeTag == null,
                        onSelected: (_) =>
                            ref.read(activeTagProvider.notifier).set(null),
                      ),
                      const SizedBox(width: 6),
                      ...allTags.map(
                        (tag) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            label: Text('#$tag'),
                            selected: activeTag == tag,
                            onSelected: (sel) => ref
                                .read(activeTagProvider.notifier)
                                .set(sel ? tag : null),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Subfolders Row
            if (query.isEmpty && visibleSubfolders.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: visibleSubfolders.map((folder) {
                      final count =
                          allDocs.where((d) => d.folderId == folder.id).length;
                      return GestureDetector(
                        onTap: () => ref
                            .read(activeFolderProvider.notifier)
                            .set(folder.id),
                        onLongPress: () async {
                          final action = await showModalBottomSheet<String>(
                            context: context,
                            builder: (ctx) => SafeArea(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ListTile(
                                    leading: const Icon(Icons.edit_rounded),
                                    title: const Text('Rename Folder'),
                                    onTap: () => Navigator.of(ctx).pop('rename'),
                                  ),
                                  ListTile(
                                    leading: const Icon(
                                      Icons.delete_outline_rounded,
                                      color: Colors.red,
                                    ),
                                    title: const Text(
                                      'Delete Folder',
                                      style: TextStyle(color: Colors.red),
                                    ),
                                    onTap: () => Navigator.of(ctx).pop('delete'),
                                  ),
                                ],
                              ),
                            ),
                          );
                          if (action == 'rename' && context.mounted) {
                            await showCreateOrRenameFolderDialog(
                              context,
                              ref,
                              existing: folder,
                            );
                          } else if (action == 'delete') {
                            await ref.read(foldersProvider.notifier).deleteFolder(folder.id);
                          }
                        },
                        child: Chip(
                          avatar: const Icon(Icons.folder_rounded,
                              color: Colors.amber, size: 18),
                          label: Text('${folder.name} ($count)'),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),

            // Empty State
            if (filtered.isEmpty && visibleSubfolders.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(22),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.1),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.document_scanner_rounded,
                            size: 52,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          query.isNotEmpty
                              ? 'No matching documents'
                              : 'No scans yet',
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Scan receipts, IDs, books, or import PDFs.\nEverything stays 100% offline on this device.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ScannerScreen(folderId: activeFolderId),
                            ),
                          ),
                          icon: const Icon(Icons.camera_alt_rounded),
                          label: const Text('Start Scanning'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (isGrid)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 110),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 0.72,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final doc = filtered[i];
                    final selected = _selectedIds.contains(doc.id);
                    return _DocGridCard(
                      doc: doc,
                      selected: selected,
                      onTap: () {
                        if (_inSelectionMode) {
                          _toggleSelect(doc.id);
                        } else {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => DocumentDetailScreen(documentId: doc.id),
                            ),
                          );
                        }
                      },
                      onLongPress: () => _toggleSelect(doc.id),
                    );
                  },
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 110),
                sliver: SliverList.builder(
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final doc = filtered[i];
                    final selected = _selectedIds.contains(doc.id);
                    return _DocListTile(
                      doc: doc,
                      selected: selected,
                      onTap: () {
                        if (_inSelectionMode) {
                          _toggleSelect(doc.id);
                        } else {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => DocumentDetailScreen(documentId: doc.id),
                            ),
                          );
                        }
                      },
                      onLongPress: () => _toggleSelect(doc.id),
                      onMore: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => ExportOptionsSheet(document: doc),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      bottomSheet: _inSelectionMode
          ? SafeArea(
              child: Material(
                elevation: 8,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _BatchBtn(
                        icon: Icons.drive_file_move_outlined,
                        label: 'Move',
                        onTap: () => _batchMove(selectedDocs, allFolders),
                      ),
                      _BatchBtn(
                        icon: Icons.copy_rounded,
                        label: 'Copy',
                        onTap: () => _batchCopy(selectedDocs),
                      ),
                      _BatchBtn(
                        icon: Icons.merge_type_rounded,
                        label: 'Merge',
                        onTap: () => _batchMerge(selectedDocs),
                      ),
                      _BatchBtn(
                        icon: Icons.share_rounded,
                        label: 'Share',
                        onTap: () => _batchShare(selectedDocs),
                      ),
                      _BatchBtn(
                        icon: Icons.delete_outline_rounded,
                        label: 'Trash',
                        color: Colors.red,
                        onTap: () => _batchTrash(selectedDocs),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : null,
    );
  }
}

class _DocGridCard extends StatelessWidget {
  const _DocGridCard({
    required this.doc,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  final ScanDocument doc;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cover = doc.coverPath;
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected
              ? Theme.of(context).colorScheme.primary
              : Colors.grey.shade200,
          width: selected ? 2.5 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  cover != null && File(cover).existsSync()
                      ? Image.file(File(cover), fit: BoxFit.cover)
                      : ColoredBox(
                          color: Colors.grey.shade100,
                          child: const Icon(
                            Icons.description_outlined,
                            size: 40,
                            color: Colors.grey,
                          ),
                        ),
                  if (selected)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: CircleAvatar(
                        radius: 13,
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        child: const Icon(Icons.check_rounded,
                            size: 16, color: Colors.white),
                      ),
                    ),
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${doc.pageCount}p',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    doc.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${DateFormat.MMMd().format(doc.updatedAt)} • ${FileStorageService.instance.formatBytes(doc.sizeBytes)}',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DocListTile extends StatelessWidget {
  const _DocListTile({
    required this.doc,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onMore,
  });

  final ScanDocument doc;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final cover = doc.coverPath;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected
              ? Theme.of(context).colorScheme.primary
              : Colors.grey.shade200,
          width: selected ? 2 : 1,
        ),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        onTap: onTap,
        onLongPress: onLongPress,
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 48,
            height: 62,
            child: cover != null && File(cover).existsSync()
                ? Image.file(File(cover), fit: BoxFit.cover)
                : const ColoredBox(
                    color: Colors.black12,
                    child: Icon(Icons.description_outlined),
                  ),
          ),
        ),
        title: Text(
          doc.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${doc.pageCount} page(s) • ${DateFormat.yMMMd().format(doc.updatedAt)} • ${FileStorageService.instance.formatBytes(doc.sizeBytes)}',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: selected
            ? Icon(Icons.check_circle_rounded,
                color: Theme.of(context).colorScheme.primary)
            : IconButton(
                icon: const Icon(Icons.share_rounded, size: 20),
                onPressed: onMore,
              ),
      ),
    );
  }
}

class _BatchBtn extends StatelessWidget {
  const _BatchBtn({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 11, color: color)),
          ],
        ),
      ),
    );
  }
}
