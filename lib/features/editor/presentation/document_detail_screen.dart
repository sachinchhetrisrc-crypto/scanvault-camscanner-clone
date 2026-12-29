import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database_helper.dart';
import '../../../core/models/page_setup.dart';
import '../../../core/models/scan_document.dart';
import '../../../core/models/scan_page.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/storage/file_storage_service.dart';
import '../../pdf_tools/presentation/export_options_sheet.dart';
import '../../pdf_tools/presentation/split_pdf_screen.dart';
import '../../pdf_tools/services/pdf_export_service.dart';
import '../../scanner/presentation/scanner_screen.dart';
import '../../scanner/services/import_service.dart';
import '../services/template_page_service.dart';
import 'page_editor_screen.dart';
import 'page_setup_sheet.dart';

class DocumentDetailScreen extends ConsumerStatefulWidget {
  const DocumentDetailScreen({super.key, required this.documentId});

  final String documentId;

  @override
  ConsumerState<DocumentDetailScreen> createState() =>
      _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends ConsumerState<DocumentDetailScreen> {
  Future<void> _renameDoc(ScanDocument doc) async {
    final ctrl = TextEditingController(text: doc.title);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Document'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (updated != null && updated.isNotEmpty) {
      await ref.read(documentsProvider.notifier).updateDocument(
            doc.copyWith(title: updated, updatedAt: DateTime.now()),
          );
    }
  }

  Future<void> _editTags(ScanDocument doc) async {
    final ctrl = TextEditingController(text: doc.tags.join(', '));
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Manage Tags'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'invoice, tax, id, work',
            helperText: 'Comma-separated tags',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (raw != null) {
      final tags = raw
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
      await ref.read(documentsProvider.notifier).updateDocument(
            doc.copyWith(tags: tags, updatedAt: DateTime.now()),
          );
    }
  }

  Future<void> _editPageSetup(ScanDocument doc) async {
    final setup = await showModalBottomSheet<PageSetup>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PageSetupSheet(initial: doc.pageSetup),
    );
    if (setup != null) {
      await ref.read(documentsProvider.notifier).updateDocument(
            doc.copyWith(pageSetup: setup, updatedAt: DateTime.now()),
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Page setup saved: ${setup.sizePreset.label}, ${setup.orientation.label}',
            ),
          ),
        );
      }
    }
  }

  Future<void> _duplicatePage(ScanDocument doc, ScanPage page) async {
    final newId = const Uuid().v4();
    final origCopy = await FileStorageService.instance
        .copyToOriginals(newId, page.originalPath);
    final procBytes = await File(page.processedPath).readAsBytes();
    final procCopy = await FileStorageService.instance
        .saveProcessedBytes(newId, procBytes);
    final dup = page.copyWith(
      id: newId,
      orderIndex: doc.pages.length,
      originalPath: origCopy,
      processedPath: procCopy,
      createdAt: DateTime.now(),
    );
    await DatabaseHelper.instance.insertPage(dup);
    await ref.read(documentsProvider.notifier).refresh();
  }

  Future<void> _deletePage(ScanDocument doc, ScanPage page) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Page?'),
        content: const Text('This page will be removed from the document.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await DatabaseHelper.instance.deletePage(page);
      await ref.read(documentsProvider.notifier).refresh();
    }
  }

  Future<void> _addPagesSheet(ScanDocument doc) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded),
              title: const Text('Scan with Camera'),
              onTap: () async {
                Navigator.of(ctx).pop();
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ScannerScreen(appendToDocument: doc),
                  ),
                );
                await ref.read(documentsProvider.notifier).refresh();
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Import from Gallery'),
              onTap: () async {
                Navigator.of(ctx).pop();
                await ImportService.importFromGallery(appendToDocument: doc);
                await ref.read(documentsProvider.notifier).refresh();
              },
            ),
            ListTile(
              leading: const Icon(Icons.note_add_rounded),
              title: const Text('Insert Note Page'),
              subtitle: const Text('Blank, Ruled, Grid, or Dotted A4 sheet'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final tpl = await showModalBottomSheet<NoteTemplate>(
                  context: context,
                  builder: (tCtx) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(14),
                          child: Text(
                            'Choose Page Template',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                          ),
                        ),
                        ...NoteTemplate.values.map(
                          (t) => ListTile(
                            leading: const Icon(Icons.description_outlined),
                            title: Text(t.label),
                            subtitle: Text(t.description),
                            onTap: () => Navigator.of(tCtx).pop(t),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
                if (tpl != null) {
                  final bytes = await TemplatePageService.generatePageBytes(tpl);
                  await ImportService.appendPagesToDocument(
                    document: doc,
                    imagesBytes: [bytes],
                    filter: DocumentFilter.original,
                    autoDetectCorners: false,
                  );
                  await ref.read(documentsProvider.notifier).refresh();
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final docsAsync = ref.watch(documentsProvider);
    final doc = docsAsync.value
        ?.where((d) => d.id == widget.documentId)
        .firstOrNull;

    if (doc == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Document')),
        body: const Center(child: Text('Document not found.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => _renameDoc(doc),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                '${doc.pageCount} page(s) • ${FileStorageService.instance.formatBytes(doc.sizeBytes)} • ${doc.pageSetup.sizePreset.label}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: Colors.grey.shade600,
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Export & Share',
            icon: const Icon(Icons.share_rounded),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => ExportOptionsSheet(document: doc),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'rename':
                  await _renameDoc(doc);
                case 'tags':
                  await _editTags(doc);
                case 'setup':
                  await _editPageSetup(doc);
                case 'split':
                  if (mounted) {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SplitPdfScreen(initialDocument: doc),
                      ),
                    );
                  }
                case 'print':
                  await PdfExportService.printDocument(doc);
                case 'lock':
                  await ref.read(documentsProvider.notifier).updateDocument(
                        doc.copyWith(isLocked: !doc.isLocked),
                      );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          doc.isLocked
                              ? 'Removed from Private Vault'
                              : 'Moved to Private Vault',
                        ),
                      ),
                    );
                  }
                case 'trash':
                  await ref.read(documentsProvider.notifier).trashDocument(doc.id);
                  if (context.mounted) Navigator.of(context).pop();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'rename', child: Text('Rename')),
              const PopupMenuItem(value: 'tags', child: Text('Edit Tags')),
              const PopupMenuItem(value: 'setup', child: Text('Page Setup')),
              const PopupMenuItem(value: 'split', child: Text('Split Pages')),
              const PopupMenuItem(value: 'print', child: Text('Print')),
              PopupMenuItem(
                value: 'lock',
                child: Text(doc.isLocked ? 'Unlock from Vault' : 'Move to Private Vault'),
              ),
              const PopupMenuItem(
                value: 'trash',
                child: Text('Move to Trash', style: TextStyle(color: Colors.red)),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (doc.tags.isNotEmpty)
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: doc.tags.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, i) => Chip(
                  label: Text('#${doc.tags[i]}', style: const TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          Expanded(
            child: doc.pages.isEmpty
                ? Center(
                    child: FilledButton.icon(
                      onPressed: () => _addPagesSheet(doc),
                      icon: const Icon(Icons.add_a_photo_rounded),
                      label: const Text('Add First Page'),
                    ),
                  )
                : ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 100),
                    itemCount: doc.pages.length,
                    onReorderItem: (oldIndex, newIndex) async {
                      final reordered = List<ScanPage>.from(doc.pages);
                      final moved = reordered.removeAt(oldIndex);
                      reordered.insert(newIndex, moved);
                      await DatabaseHelper.instance.reorderPages(doc.id, reordered);
                      await ref.read(documentsProvider.notifier).refresh();
                    },
                    itemBuilder: (_, i) {
                      final page = doc.pages[i];
                      return Card(
                        key: ValueKey(page.id),
                        margin: const EdgeInsets.only(bottom: 12),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => PageEditorScreen(
                                  document: doc,
                                  page: page,
                                ),
                              ),
                            );
                            await ref.read(documentsProvider.notifier).refresh();
                          },
                          child: Row(
                            children: [
                              Container(
                                width: 92,
                                height: 124,
                                color: Colors.grey.shade200,
                                child: Image.file(
                                  File(page.processedPath),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) =>
                                      const Icon(Icons.broken_image_rounded),
                                ),
                              ),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Page ${i + 1}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 16,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Filter: ${page.filter.label}',
                                        style: TextStyle(
                                          color: Colors.grey.shade600,
                                          fontSize: 12,
                                        ),
                                      ),
                                      if (page.watermark.enabled)
                                        const Text(
                                          'Watermark applied',
                                          style: TextStyle(
                                            color: Colors.teal,
                                            fontSize: 11,
                                          ),
                                        ),
                                      if (page.annotations.isNotEmpty)
                                        Text(
                                          '${page.annotations.length} markup(s)',
                                          style: const TextStyle(
                                            color: Colors.orange,
                                            fontSize: 11,
                                          ),
                                        ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          IconButton.outlined(
                                            iconSize: 18,
                                            tooltip: 'Edit page',
                                            icon: const Icon(Icons.tune_rounded),
                                            onPressed: () async {
                                              await Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) => PageEditorScreen(
                                                    document: doc,
                                                    page: page,
                                                  ),
                                                ),
                                              );
                                              await ref
                                                  .read(documentsProvider.notifier)
                                                  .refresh();
                                            },
                                          ),
                                          const SizedBox(width: 6),
                                          IconButton.outlined(
                                            iconSize: 18,
                                            tooltip: 'Duplicate page',
                                            icon: const Icon(Icons.copy_rounded),
                                            onPressed: () => _duplicatePage(doc, page),
                                          ),
                                          const SizedBox(width: 6),
                                          IconButton.outlined(
                                            iconSize: 18,
                                            tooltip: 'Delete page',
                                            icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              color: Colors.red,
                                            ),
                                            onPressed: () => _deletePage(doc, page),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const Padding(
                                padding: EdgeInsets.only(right: 12),
                                child: Icon(Icons.drag_handle_rounded, color: Colors.grey),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addPagesSheet(doc),
        icon: const Icon(Icons.add_a_photo_rounded),
        label: const Text('Add Page'),
      ),
    );
  }
}
