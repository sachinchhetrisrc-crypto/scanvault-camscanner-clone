import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/storage/file_storage_service.dart';
import '../../security/presentation/pin_setup_screen.dart';
import '../../security/services/backup_crypto.dart';
import '../../security/services/backup_service.dart';
import '../../security/services/security_service.dart';
import 'trash_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _hasPin = false;
  bool _appLock = false;
  bool _biometric = false;
  bool _canBiometric = false;
  bool _vaultSecure = true;
  int _storageBytes = 0;
  bool _busyBackup = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final hasPin = await SecurityService.instance.hasPin();
    final appLock = await SecurityService.instance.isAppLockEnabled();
    final bio = await SecurityService.instance.isBiometricEnabled();
    final canBio = await SecurityService.instance.canUseBiometrics();
    final vaultSec = await SecurityService.instance.isVaultScreenshotBlockEnabled();
    final bytes = await FileStorageService.instance.totalStorageBytes();
    if (mounted) {
      setState(() {
        _hasPin = hasPin;
        _appLock = appLock;
        _biometric = bio;
        _canBiometric = canBio;
        _vaultSecure = vaultSec;
        _storageBytes = bytes;
      });
    }
  }

  Future<String?> _promptPassphrase({
    required String title,
    required String hint,
    String confirmLabel = 'Continue',
    bool allowBlank = false,
  }) async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Passphrase',
            helperText: hint,
            prefixIcon: const Icon(Icons.key_rounded),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          if (allowBlank)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(''),
              child: const Text('Unencrypted .zip'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  Future<void> _backupZip() async {
    final pass = await _promptPassphrase(
      title: 'Encrypt Backup?',
      hint: 'Enter a passphrase for AES-256-GCM (.svbak), or export plain .zip.',
      confirmLabel: 'Encrypt & Export',
      allowBlank: true,
    );
    if (pass == null) return;

    setState(() => _busyBackup = true);
    try {
      final result = await BackupService.createBackupZip(
        shareAfter: true,
        password: pass,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${result.encrypted ? 'Encrypted' : 'Backed up'} ${result.fileCount} files (${FileStorageService.instance.formatBytes(result.sizeBytes)})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = false);
    }
  }

  Future<void> _restoreZip() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore from Backup?'),
        content: const Text(
          'Restoring will replace your current local library with the selected .zip or encrypted .svbak archive.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _busyBackup = true);
    try {
      final count = await BackupService.restoreFromBackupZip(
        requestPassword: () => _promptPassphrase(
          title: 'Decrypt Backup',
          hint: 'Enter the passphrase used when creating this .svbak archive.',
          confirmLabel: 'Decrypt & Restore',
        ),
      );
      if (count != null) {
        await ref.read(foldersProvider.notifier).refresh();
        await ref.read(documentsProvider.notifier).refresh();
        await ref.read(signaturesProvider.notifier).refresh();
        await _load();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Restored $count item(s) from backup')),
          );
        }
      }
    } on WrongBackupPasswordException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyBackup = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);
    final docs = ref.watch(documentsProvider).value ?? const [];
    final trashedCount = docs.where((d) => d.isTrashed).length;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionTitle('Appearance'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: Icon(Icons.brightness_auto_rounded),
                    label: Text('System'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_rounded),
                    label: Text('Light'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_rounded),
                    label: Text('Dark'),
                  ),
                ],
                selected: {themeMode},
                onSelectionChanged: (s) =>
                    ref.read(themeModeProvider.notifier).setMode(s.first),
              ),
            ),
          ),

          const SizedBox(height: 18),
          _SectionTitle('Security & Privacy'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.pin_rounded),
                  title: Text(_hasPin ? 'Change Security PIN' : 'Set Security PIN'),
                  subtitle: Text(_hasPin ? 'PIN is configured' : 'Required for App Lock & Vault'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    final changed = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(builder: (_) => const PinSetupScreen()),
                    );
                    if (changed == true) await _load();
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.lock_outline_rounded),
                  title: const Text('App-Level Lock'),
                  subtitle: const Text('Require PIN / Biometrics when opening ScanVault'),
                  value: _appLock,
                  onChanged: (v) async {
                    if (v && !_hasPin) {
                      final created = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(builder: (_) => const PinSetupScreen()),
                      );
                      if (created != true) return;
                    }
                    await SecurityService.instance.setAppLockEnabled(v);
                    await _load();
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint_rounded),
                  title: const Text('Biometric Unlock'),
                  subtitle: Text(
                    _canBiometric
                        ? 'Use Fingerprint / Face ID'
                        : 'Not supported on this device',
                  ),
                  value: _biometric,
                  onChanged: _canBiometric
                      ? (v) async {
                          await SecurityService.instance.setBiometricEnabled(v);
                          await _load();
                        }
                      : null,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.screenshot_outlined),
                  title: const Text('Block Screenshots in Vault'),
                  subtitle: const Text('Enable Android FLAG_SECURE inside Private Vault'),
                  value: _vaultSecure,
                  onChanged: (v) async {
                    await SecurityService.instance.setVaultScreenshotBlockEnabled(v);
                    await _load();
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),
          _SectionTitle('Offline Backup & Storage'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.enhanced_encryption_rounded),
                  title: const Text('Export Library Backup (.svbak / .zip)'),
                  subtitle: const Text('Optional AES-256-GCM encrypted offline archive'),
                  trailing: _busyBackup
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.share_rounded),
                  onTap: _busyBackup ? null : _backupZip,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.unarchive_rounded),
                  title: const Text('Restore from Backup (.svbak / .zip)'),
                  subtitle: const Text('Import an encrypted or plain ScanVault archive'),
                  onTap: _busyBackup ? null : _restoreZip,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: const Text('Trash / Recycle Bin'),
                  subtitle: Text('$trashedCount deleted document(s)'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const TrashScreen()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.auto_delete_outlined),
                  title: const Text('Auto-Empty Trash'),
                  subtitle: Text(
                    ref.watch(autoEmptyTrashDaysProvider) == 0
                        ? 'Never automatically delete'
                        : 'Purge after ${ref.watch(autoEmptyTrashDaysProvider)} days',
                  ),
                  trailing: DropdownButton<int>(
                    value: ref.watch(autoEmptyTrashDaysProvider),
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 0, child: Text('Never')),
                      DropdownMenuItem(value: 7, child: Text('7 days')),
                      DropdownMenuItem(value: 15, child: Text('15 days')),
                      DropdownMenuItem(value: 30, child: Text('30 days')),
                    ],
                    onChanged: (v) async {
                      if (v != null) {
                        await ref
                            .read(autoEmptyTrashDaysProvider.notifier)
                            .setDays(v);
                        await ref.read(documentsProvider.notifier).refresh();
                      }
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.storage_rounded),
                  title: const Text('Local Storage Used'),
                  trailing: Text(
                    FileStorageService.instance.formatBytes(_storageBytes),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor:
                        Theme.of(context).colorScheme.primary.withValues(alpha: 0.14),
                    child: Icon(
                      Icons.verified_user_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ScanVault v1.3.0',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '100% Offline • Zero AI • Zero Cloud • Classic CV & AES-256 Vault',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}
