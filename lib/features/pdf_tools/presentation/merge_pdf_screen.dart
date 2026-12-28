import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/scan_document.dart';
import '../../../core/providers/app_providers.dart';
import '../../editor/presentation/document_detail_screen.dart';
import '../services/pdf_export_service.dart';

class MergePdfScreen extends ConsumerStatefulWidget {
  const MergePdfScreen({super.key, this.preselected = const []});

  final List<ScanDocument> preselected;

  @override
  ConsumerState<MergePdfScreen> createState() => _MergePdfScreenState();
}

class _MergePdfScreenState extends ConsumerState<MergePdfScreen> {
  final List<ScanDocument> _selected = [];
  final _titleCtrl = TextEditingController();
  bool _merging = false;

  @override
  void initState() {
    super.initState();
    _selected.addAll(widget.preselected);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  Future<void> _merge() async {
    if (_selected.length < 2) return;
    setState(() => _merging = true);
    try {
      final merged = await PdfExportService.mergeDocuments(
        _selected,
        newTitle: _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
      );
      await ref.read(documentsProvider.notifier).refresh();
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => DocumentDetailScreen(documentId: merged.id),
        ),
      );
    } finally {
      if (mounted) setState(() => _merging = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allDocs = (ref.watch(documentsProvider).value ?? const [])
        .where((d) => !d.isTrashed && !d.isLocked)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Merge Documents'),
        actions: [
          TextButton(
            onPressed: _selected.length >= 2 && !_merging ? _merge : null,
            child: _merging
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    'Merge (${_selected.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Merged Document Name (optional)',
                prefixIcon: Icon(Icons.merge_type_rounded),
              ),
            ),
          ),
          if (_selected.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Order (drag to reorder)',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
            ),
            SizedBox(
              height: 110,
              child: ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: _selected.length,
                onReorderItem: (oldIndex, newIndex) {
                  setState(() {
                    final item = _selected.removeAt(oldIndex);
                    _selected.insert(newIndex, item);
                  });
                },
                itemBuilder: (_, i) {
                  final d = _selected[i];
                  return Container(
                    key: ValueKey(d.id),
                    width: 140,
                    margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 11,
                                  child: Text(
                                    '${i + 1}',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                                const Spacer(),
                                InkWell(
                                  onTap: () => setState(() => _selected.removeAt(i)),
                                  child: const Icon(Icons.close_rounded, size: 16),
                                ),
                              ],
                            ),
                            const Spacer(),
                            Text(
                              d.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              '${d.pageCount} pages',
                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(),
          ],
          Expanded(
            child: ListView.builder(
              itemCount: allDocs.length,
              itemBuilder: (_, i) {
                final doc = allDocs[i];
                final picked = _selected.any((s) => s.id == doc.id);
                return CheckboxListTile(
                  value: picked,
                  title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${doc.pageCount} page(s)'),
                  onChanged: (v) {
                    setState(() {
                      if (v == true) {
                        _selected.add(doc);
                      } else {
                        _selected.removeWhere((s) => s.id == doc.id);
                      }
                    });
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
