import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/storage/file_storage_service.dart';
import '../../editor/presentation/document_detail_screen.dart';
import '../../scanner/presentation/scanner_screen.dart';
import '../services/security_service.dart';
import 'lock_screen.dart';
import 'pin_setup_screen.dart';

class PrivateVaultScreen extends ConsumerStatefulWidget {
  const PrivateVaultScreen({super.key});

  @override
  ConsumerState<PrivateVaultScreen> createState() => _PrivateVaultScreenState();
}

class _PrivateVaultScreenState extends ConsumerState<PrivateVaultScreen> {
  bool _unlocked = false;
  bool _hasPin = false;
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    SecurityService.instance.setSecureScreen(false);
    super.dispose();
  }

  Future<void> _applySecureFlag(bool unlocked) async {
    final block = await SecurityService.instance.isVaultScreenshotBlockEnabled();
    await SecurityService.instance.setSecureScreen(unlocked && block);
  }

  Future<void> _check() async {
    final hasPin = await SecurityService.instance.hasPin();
    if (mounted) {
      setState(() {
        _hasPin = hasPin;
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (!_hasPin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Private Vault')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 64,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'Secure Your Sensitive Scans',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Set a local PIN (and optional Fingerprint/FaceID) to lock private documents away from the main library.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: () async {
                    final created = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(builder: (_) => const PinSetupScreen()),
                    );
                    if (created == true) {
                      setState(() {
                        _hasPin = true;
                        _unlocked = true;
                      });
                      await _applySecureFlag(true);
                    }
                  },
                  icon: const Icon(Icons.lock_outline_rounded),
                  label: const Text('Set Up PIN'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!_unlocked) {
      return LockScreen(
        title: 'Unlock Private Vault',
        subtitle: 'Authenticate locally to access locked documents',
        onUnlocked: () {
          setState(() => _unlocked = true);
          _applySecureFlag(true);
        },
      );
    }

    final lockedDocs = (ref.watch(documentsProvider).value ?? const [])
        .where((d) => !d.isTrashed && d.isLocked)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Private Vault'),
        actions: [
          IconButton(
            tooltip: 'Lock Vault',
            icon: const Icon(Icons.lock_rounded),
            onPressed: () {
              setState(() => _unlocked = false);
              _applySecureFlag(false);
            },
          ),
        ],
      ),
      body: lockedDocs.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(28),
                child: Text(
                  'Your Private Vault is empty.\nScan directly here or move any document from its menu → "Move to Private Vault".',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey),
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: lockedDocs.length,
              itemBuilder: (_, i) {
                final doc = lockedDocs[i];
                final cover = doc.coverPath;
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 48,
                        height: 60,
                        child: cover != null && File(cover).existsSync()
                            ? Image.file(File(cover), fit: BoxFit.cover)
                            : const ColoredBox(
                                color: Colors.black12,
                                child: Icon(Icons.lock_outline_rounded),
                              ),
                      ),
                    ),
                    title: Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${doc.pageCount} page(s) • ${FileStorageService.instance.formatBytes(doc.sizeBytes)}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Move back to main library',
                      icon: const Icon(Icons.lock_open_rounded),
                      onPressed: () => ref.read(documentsProvider.notifier).updateDocument(
                            doc.copyWith(isLocked: false),
                          ),
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => DocumentDetailScreen(documentId: doc.id),
                      ),
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const ScannerScreen(isLocked: true),
          ),
        ),
        icon: const Icon(Icons.add_a_photo_rounded),
        label: const Text('Scan to Vault'),
      ),
    );
  }
}
