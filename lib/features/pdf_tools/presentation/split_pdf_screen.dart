import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/scan_document.dart';
import '../../../core/providers/app_providers.dart';
import '../../editor/presentation/document_detail_screen.dart';
import '../services/pdf_export_service.dart';

class SplitPdfScreen extends ConsumerStatefulWidget {
  const SplitPdfScreen({super.key, this.initialDocument});

  final ScanDocument? initialDocument;

  @override
  ConsumerState<SplitPdfScreen> createState() => _SplitPdfScreenState();
}

class _SplitPdfScreenState extends ConsumerState<SplitPdfScreen> {
  ScanDocument? _doc;
  final Set<int> _selectedIndices = {};
  final _rangeCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();
  bool _splitting = false;

  @override
  void initState() {
    super.initState();
    _doc = widget.initialDocument;
  }

  @override
  void dispose() {
    _rangeCtrl.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  void _applyRangeText() {
    final doc = _doc;
    if (doc == null) return;
    final parsed = PdfExportService.parsePageRanges(_rangeCtrl.text, doc.pageCount);
    setState(() {
      _selectedIndices
        ..clear()
        ..addAll(parsed);
    });
  }

  Future<void> _split() async {
    final doc = _doc;
    if (doc == null || _selectedIndices.isEmpty) return;
    setState(() => _splitting = true);
    try {
      final sorted = _selectedIndices.toList()..sort();
      final result = await PdfExportService.splitDocument(
        doc,
        sorted,
        newTitle: _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
      );
      await ref.read(documentsProvider.notifier).refresh();
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => DocumentDetailScreen(documentId: result.id),
        ),
      );
    } finally {
      if (mounted) setState(() => _splitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allDocs = (ref.watch(documentsProvider).value ?? const [])
        .where((d) => !d.isTrashed && !d.isLocked && d.pageCount > 0)
        .toList();

    final doc = _doc;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Split Document'),
        actions: [
          if (doc != null)
            TextButton(
              onPressed: _selectedIndices.isNotEmpty && !_splitting ? _split : null,
              child: Text(
                'Extract (${_selectedIndices.length})',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      body: doc == null
          ? ListView.builder(
              itemCount: allDocs.length,
              itemBuilder: (_, i) {
                final d = allDocs[i];
                return ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.description_rounded)),
                  title: Text(d.title),
                  subtitle: Text('${d.pageCount} pages'),
                  onTap: () => setState(() => _doc = d),
                );
              },
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    children: [
                      TextField(
                        controller: _titleCtrl,
                        decoration: InputDecoration(
                          labelText: 'New Document Title (optional)',
                          hintText: '${doc.title} (Split)',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _rangeCtrl,
                              decoration: InputDecoration(
                                labelText: 'Page Ranges (e.g. 1-3, 5)',
                                hintText: '1-${doc.pageCount}',
                              ),
                              onSubmitted: (_) => _applyRangeText(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: _applyRangeText,
                            child: const Text('Select'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.all(14),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 0.72,
                    ),
                    itemCount: doc.pages.length,
                    itemBuilder: (_, i) {
                      final page = doc.pages[i];
                      final selected = _selectedIndices.contains(i);
                      return InkWell(
                        onTap: () {
                          setState(() {
                            if (selected) {
                              _selectedIndices.remove(i);
                            } else {
                              _selectedIndices.add(i);
                            }
                          });
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.grey.shade300,
                              width: selected ? 3 : 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.file(
                                File(page.processedPath),
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const Icon(Icons.description_outlined),
                              ),
                              Positioned(
                                top: 6,
                                right: 6,
                                child: CircleAvatar(
                                  radius: 12,
                                  backgroundColor: selected
                                      ? Theme.of(context).colorScheme.primary
                                      : Colors.black54,
                                  child: Icon(
                                    selected ? Icons.check_rounded : Icons.circle_outlined,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              Positioned(
                                bottom: 0,
                                left: 0,
                                right: 0,
                                child: Container(
                                  color: Colors.black54,
                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                  child: Text(
                                    '${i + 1}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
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
    );
  }
}
