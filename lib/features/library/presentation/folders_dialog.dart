import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/models/folder.dart';
import '../../../core/providers/app_providers.dart';

Future<Folder?> showCreateOrRenameFolderDialog(
  BuildContext context,
  WidgetRef ref, {
  Folder? existing,
  String? parentId,
}) async {
  final ctrl = TextEditingController(text: existing?.name ?? '');
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(existing == null ? 'New Folder' : 'Rename Folder'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Folder Name',
          hintText: 'Receipts, Tax 2026, Contracts...',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
          child: Text(existing == null ? 'Create' : 'Save'),
        ),
      ],
    ),
  );
  if (name == null || name.isEmpty) return null;

  if (existing != null) {
    final updated = existing.copyWith(name: name);
    await ref.read(foldersProvider.notifier).updateFolder(updated);
    return updated;
  }

  final created = Folder(
    id: const Uuid().v4(),
    name: name,
    parentId: parentId,
    createdAt: DateTime.now(),
  );
  await ref.read(foldersProvider.notifier).addFolder(created);
  return created;
}

Future<String?> showPickFolderDialog(
  BuildContext context,
  List<Folder> folders, {
  String title = 'Move to Folder',
}) {
  return showModalBottomSheet<String?>(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(12),
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.home_outlined),
            title: const Text('Root Library (No Folder)'),
            onTap: () => Navigator.of(ctx).pop('__ROOT__'),
          ),
          ...folders.map(
            (f) => ListTile(
              leading: const Icon(Icons.folder_rounded, color: Colors.amber),
              title: Text(f.name),
              subtitle: f.parentId != null ? const Text('Subfolder') : null,
              onTap: () => Navigator.of(ctx).pop(f.id),
            ),
          ),
        ],
      ),
    ),
  );
}
