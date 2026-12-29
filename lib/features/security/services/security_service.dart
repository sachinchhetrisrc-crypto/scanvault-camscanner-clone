import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SecurityService {
  SecurityService._();
  static final SecurityService instance = SecurityService._();

  static const _channel = MethodChannel('com.scanvault.scanvault/security');
  static const _pinHashKey = 'sv_pin_hash';
  static const _pinSaltKey = 'sv_pin_salt';
  static const _appLockKey = 'sv_app_lock_enabled';
  static const _biometricKey = 'sv_biometric_enabled';
  static const _vaultSecureKey = 'sv_vault_flag_secure';
  static const _failedAttemptsKey = 'sv_pin_failed_attempts';
  static const _lockoutUntilKey = 'sv_pin_lockout_until_ms';

  final LocalAuthentication _auth = LocalAuthentication();

  Future<int> remainingLockoutSeconds() async {
    final prefs = await SharedPreferences.getInstance();
    final untilMs = prefs.getInt(_lockoutUntilKey) ?? 0;
    final diff = untilMs - DateTime.now().millisecondsSinceEpoch;
    return diff > 0 ? (diff / 1000).ceil() : 0;
  }

  Future<void> recordFailedPinAttempt() async {
    final prefs = await SharedPreferences.getInstance();
    final attempts = (prefs.getInt(_failedAttemptsKey) ?? 0) + 1;
    await prefs.setInt(_failedAttemptsKey, attempts);
    if (attempts >= 5) {
      // 30s at 5, 60s at 6, 120s at 7, capped at 300s (5 minutes)
      final shift = (attempts - 5).clamp(0, 4);
      final cooldownSec = (30 * (1 << shift)).clamp(30, 300);
      final untilMs = DateTime.now().millisecondsSinceEpoch + cooldownSec * 1000;
      await prefs.setInt(_lockoutUntilKey, untilMs);
    }
  }

  Future<void> resetFailedPinAttempts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_failedAttemptsKey);
    await prefs.remove(_lockoutUntilKey);
  }

  Future<bool> isVaultScreenshotBlockEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_vaultSecureKey) ?? true;
  }

  Future<void> setVaultScreenshotBlockEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_vaultSecureKey, enabled);
  }

  /// Toggles Android WindowManager FLAG_SECURE (blocks screenshots and blurs
  /// recents switcher preview). Safely no-ops on platforms without a handler.
  Future<void> setSecureScreen(bool enabled) async {
    try {
      await _channel.invokeMethod<bool>(
        'setSecureScreen',
        {'enabled': enabled},
      );
    } on MissingPluginException {
      // Non-Android / test environment
    } on PlatformException {
      // Ignore gracefully
    }
  }

  String _generateSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  String _hashPin(String pin, String salt) {
    final bytes = utf8.encode('$salt::$pin::scanvault');
    return sha256.convert(bytes).toString();
  }

  Future<bool> hasPin() async {
    final prefs = await SharedPreferences.getInstance();
    final hash = prefs.getString(_pinHashKey);
    return hash != null && hash.isNotEmpty;
  }

  Future<void> setPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final salt = _generateSalt();
    await prefs.setString(_pinSaltKey, salt);
    await prefs.setString(_pinHashKey, _hashPin(pin, salt));
  }

  Future<void> removePin() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pinHashKey);
    await prefs.remove(_pinSaltKey);
    await prefs.setBool(_appLockKey, false);
  }

  Future<bool> verifyPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final salt = prefs.getString(_pinSaltKey);
    final expected = prefs.getString(_pinHashKey);
    if (salt == null || expected == null) return false;
    return _hashPin(pin, salt) == expected;
  }

  Future<bool> isAppLockEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getBool(_appLockKey) ?? false) && await hasPin();
  }

  Future<void> setAppLockEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_appLockKey, enabled);
  }

  Future<bool> isBiometricEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_biometricKey) ?? false;
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_biometricKey, enabled);
  }

  Future<bool> canUseBiometrics() async {
    try {
      final supported = await _auth.isDeviceSupported();
      final canCheck = await _auth.canCheckBiometrics;
      return supported && canCheck;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticateBiometric({
    String reason = 'Unlock ScanVault',
  }) async {
    try {
      final available = await canUseBiometrics();
      if (!available) return false;
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
    } on LocalAuthException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
