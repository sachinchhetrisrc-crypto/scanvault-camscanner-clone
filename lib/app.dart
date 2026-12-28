import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/providers/app_providers.dart';
import 'core/theme/app_theme.dart';
import 'features/library/presentation/home_shell.dart';
import 'features/security/presentation/lock_screen.dart';
import 'features/security/services/security_service.dart';

class ScanVaultApp extends ConsumerStatefulWidget {
  const ScanVaultApp({super.key});

  @override
  ConsumerState<ScanVaultApp> createState() => _ScanVaultAppState();
}

class _ScanVaultAppState extends ConsumerState<ScanVaultApp>
    with WidgetsBindingObserver {
  bool _checkingLock = true;
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAppLock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _checkAppLock();
    }
  }

  Future<void> _checkAppLock() async {
    final enabled = await SecurityService.instance.isAppLockEnabled();
    await SecurityService.instance.setSecureScreen(enabled);
    if (mounted) {
      setState(() {
        _locked = enabled;
        _checkingLock = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'ScanVault',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: _checkingLock
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : _locked
              ? LockScreen(
                  onUnlocked: () {
                    SecurityService.instance.setSecureScreen(false);
                    setState(() => _locked = false);
                  },
                )
              : const HomeShell(),
    );
  }
}
