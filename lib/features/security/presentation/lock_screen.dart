import 'dart:async';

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
  int _lockoutSec = 0;
  Timer? _lockoutTimer;

  @override
  void initState() {
    super.initState();
    _syncLockout();
    _checkBiometric();
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    super.dispose();
  }

  Future<void> _syncLockout() async {
    final rem = await SecurityService.instance.remainingLockoutSeconds();
    if (!mounted) return;
    setState(() => _lockoutSec = rem);
    _lockoutTimer?.cancel();
    if (rem > 0) {
      _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        setState(() {
          _lockoutSec--;
          if (_lockoutSec <= 0) {
            _lockoutSec = 0;
            _error = '';
            t.cancel();
          }
        });
      });
    }
  }

  Future<void> _checkBiometric() async {
    final enabled = await SecurityService.instance.isBiometricEnabled();
    final canUse = await SecurityService.instance.canUseBiometrics();
    if (mounted) {
      setState(() => _biometricAvailable = enabled && canUse);
    }
    if (enabled && canUse && _lockoutSec == 0) {
      await _triggerBiometric();
    }
  }

  Future<void> _triggerBiometric() async {
    final ok = await SecurityService.instance.authenticateBiometric(
      reason: widget.title,
    );
    if (ok && mounted) {
      await SecurityService.instance.resetFailedPinAttempts();
      widget.onUnlocked();
    }
  }

  Future<void> _onDigit(String digit) async {
    if (_lockoutSec > 0 || _pin.length >= 6) return;
    setState(() {
      _pin += digit;
      _error = '';
    });
    if (_pin.length == 4 || _pin.length == 6) {
      final ok = await SecurityService.instance.verifyPin(_pin);
      if (ok && mounted) {
        await SecurityService.instance.resetFailedPinAttempts();
        widget.onUnlocked();
      } else if (_pin.length == 6 && mounted) {
        await _handleWrongPin();
      }
    }
  }

  Future<void> _handleWrongPin() async {
    await SecurityService.instance.recordFailedPinAttempt();
    final rem = await SecurityService.instance.remainingLockoutSeconds();
    if (!mounted) return;
    setState(() {
      _pin = '';
      _error = rem > 0
          ? 'Too many attempts. Try again in ${rem}s.'
          : 'Incorrect PIN. Try again.';
    });
    if (rem > 0) await _syncLockout();
  }

  void _onBackspace() {
    if (_pin.isEmpty || _lockoutSec > 0) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submitPin() async {
    if (_lockoutSec > 0) return;
    final ok = await SecurityService.instance.verifyPin(_pin);
    if (ok && mounted) {
      await SecurityService.instance.resetFailedPinAttempts();
      widget.onUnlocked();
    } else if (mounted) {
      await _handleWrongPin();
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final lockedOut = _lockoutSec > 0;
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
                  color: (lockedOut ? Colors.red : primary).withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  lockedOut ? Icons.timer_off_rounded : Icons.lock_rounded,
                  size: 40,
                  color: lockedOut ? Colors.red : primary,
                ),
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
                lockedOut
                    ? 'Locked out for ${_lockoutSec}s due to failed attempts'
                    : widget.subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: lockedOut ? Colors.red : Colors.grey.shade600,
                  fontSize: 13,
                ),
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
                  lockedOut ? 'Wait ${_lockoutSec}s...' : _error,
                  style: const TextStyle(color: Colors.red, fontSize: 13),
                ),
              ),
              const SizedBox(height: 16),
              _buildKeypad(lockedOut),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKeypad(bool lockedOut) {
    Widget key(String label, {VoidCallback? onTap, Widget? child}) {
      return SizedBox(
        width: 72,
        height: 72,
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: lockedOut ? null : (onTap ?? () => _onDigit(label)),
            child: Center(
              child: Opacity(
                opacity: lockedOut ? 0.4 : 1.0,
                child: child ??
                    Text(
                      label,
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                    ),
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
