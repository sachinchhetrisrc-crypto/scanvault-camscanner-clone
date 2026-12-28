import 'package:material_ui/material_ui.dart';

import '../services/security_service.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({
    super.key,
    required this.onUnlocked,
    this.title = 'ScanVault Locked',
    this.subtitle = 'Enter your PIN or use biometrics to unlock',
    this.allowCancel = false,
  });

  final VoidCallback onUnlocked;
  final String title;
  final String subtitle;
  final bool allowCancel;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _pin = '';
  String _error = '';
  bool _biometricAvailable = false;

  @override
  void initState() {
    super.initState();
    _checkBiometric();
  }

  Future<void> _checkBiometric() async {
    final enabled = await SecurityService.instance.isBiometricEnabled();
    final canUse = await SecurityService.instance.canUseBiometrics();
    if (mounted) {
      setState(() => _biometricAvailable = enabled && canUse);
    }
    if (enabled && canUse) {
      await _triggerBiometric();
    }
  }

  Future<void> _triggerBiometric() async {
    final ok = await SecurityService.instance.authenticateBiometric(
      reason: widget.title,
    );
    if (ok && mounted) {
      widget.onUnlocked();
    }
  }

  Future<void> _onDigit(String digit) async {
    if (_pin.length >= 6) return;
    setState(() {
      _pin += digit;
      _error = '';
    });
    if (_pin.length == 4 || _pin.length == 6) {
      final ok = await SecurityService.instance.verifyPin(_pin);
      if (ok && mounted) {
        widget.onUnlocked();
      } else if (_pin.length == 6 && mounted) {
        setState(() {
          _error = 'Incorrect PIN. Try again.';
          _pin = '';
        });
      }
    }
  }

  void _onBackspace() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submitPin() async {
    final ok = await SecurityService.instance.verifyPin(_pin);
    if (ok && mounted) {
      widget.onUnlocked();
    } else if (mounted) {
      setState(() {
        _error = 'Incorrect PIN. Try again.';
        _pin = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: widget.allowCancel
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(false),
              ),
            )
          : null,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          child: Column(
            children: [
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.lock_rounded, size: 40, color: primary),
              ),
              const SizedBox(height: 18),
              Text(
                widget.title,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
              const SizedBox(height: 28),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(4, (i) {
                  final filled = i < _pin.length;
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled ? primary : Colors.transparent,
                      border: Border.all(
                        color: filled ? primary : Colors.grey.shade400,
                        width: 2,
                      ),
                    ),
                  );
                }),
              ),
              if (_pin.length > 4)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${_pin.length} digits entered',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ),
              const SizedBox(height: 12),
              SizedBox(
                height: 20,
                child: Text(
                  _error,
                  style: const TextStyle(color: Colors.red, fontSize: 13),
                ),
              ),
              const SizedBox(height: 16),
              _buildKeypad(),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKeypad() {
    Widget key(String label, {VoidCallback? onTap, Widget? child}) {
      return SizedBox(
        width: 72,
        height: 72,
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap ?? () => _onDigit(label),
            child: Center(
              child: child ??
                  Text(
                    label,
                    style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                  ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [key('1'), key('2'), key('3')],
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [key('4'), key('5'), key('6')],
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [key('7'), key('8'), key('9')],
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            if (_biometricAvailable)
              key(
                '',
                onTap: _triggerBiometric,
                child: const Icon(Icons.fingerprint_rounded, size: 30),
              )
            else
              key(
                '',
                onTap: _pin.isNotEmpty ? _submitPin : null,
                child: const Icon(Icons.check_rounded, size: 26),
              ),
            key('0'),
            key(
              '',
              onTap: _onBackspace,
              child: const Icon(Icons.backspace_outlined, size: 24),
            ),
          ],
        ),
      ],
    );
  }
}
