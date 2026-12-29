import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/storage/file_storage_service.dart';

class TrashScreen extends ConsumerWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final retentionDays = ref.watch(autoEmptyTrashDaysProvider);
    final trashed = (ref.watch(documentsProvider).value ?? const [])
        .where((d) => d.isTrashed)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('Trash (${trashed.length})'),
        actions: [
          if (trashed.isNotEmpty)
            TextButton.icon(
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Empty Trash?'),
                    content: Text(
                      'Permanently delete ${trashed.length} document(s)? This cannot be undone.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: Colors.red),
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: const Text('Empty'),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  await ref.read(documentsProvider.notifier).emptyTrash();
                }
              },
              icon: const Icon(Icons.delete_forever_rounded, color: Colors.red),
              label: const Text('Empty', style: TextStyle(color: Colors.red)),
            ),
        ],
      ),
      body: trashed.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.delete_outline_rounded, size: 56, color: Colors.grey),
                  SizedBox(height: 10),
                  Text('Trash is empty', style: TextStyle(color: Colors.grey)),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: trashed.length,
              itemBuilder: (_, i) {
                final doc = trashed[i];
                final cover = doc.coverPath;
                String expiryNote = '';
                if (retentionDays > 0 && doc.trashedAt != null) {
                  final age = DateTime.now().difference(doc.trashedAt!).inDays;
                  final left = (retentionDays - age).clamp(0, retentionDays);
                  expiryNote = ' • Auto-deletes in ${left}d';
                }
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 46,
                        height: 58,
                        child: cover != null && File(cover).existsSync()
                            ? Image.file(File(cover), fit: BoxFit.cover)
                            : const ColoredBox(
                                color: Colors.black12,
                                child: Icon(Icons.description_outlined),
                              ),
                      ),
                    ),
                    title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      'Deleted ${doc.trashedAt != null ? DateFormat.yMMMd().format(doc.trashedAt!) : ''} • ${FileStorageService.instance.formatBytes(doc.sizeBytes)}$expiryNote',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Restore',
                          icon: const Icon(Icons.restore_rounded, color: Colors.teal),
                          onPressed: () =>
                              ref.read(documentsProvider.notifier).restoreDocument(doc.id),
                        ),
                        IconButton(
                          tooltip: 'Delete Forever',
                          icon: const Icon(
                            Icons.delete_forever_rounded,
                            color: Colors.red,
                          ),
                          onPressed: () => ref
                              .read(documentsProvider.notifier)
                              .permanentlyDelete(doc.id),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
