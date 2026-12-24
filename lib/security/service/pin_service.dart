import 'dart:convert';
import 'dart:math';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'package:finance/security/service/secure_store.dart';

class PinService {
  PinService._();

  static PinStorage _s = SecureStore.instance;

  static DateTime Function() _clock = DateTime.now;

  static const int _iterations = 600000;
  static const String _format = 'pbkdf2_sha256';

  static const int maxFailedAttempts = 5;
  static const Duration lockDuration = Duration(seconds: 30);

  static const String _attemptsKey = 'pin_failed_attempts';
  static const String _lockedUntilKey = 'pin_locked_until_ms';

  /// تزریق ذخیره‌سازی و ساعت آزمایشی؛ فقط برای تست
  @visibleForTesting
  static void configureForTesting({
    required PinStorage storage,
    DateTime Function()? clock,
  }) {
    _s = storage;
    _clock = clock ?? DateTime.now;
  }

  /// بازگرداندن وابستگی‌های واقعی بعد از پایان تست
  @visibleForTesting
  static void resetTestingConfiguration() {
    _s = SecureStore.instance;
    _clock = DateTime.now;
  }

  static Future<void> initialize() async {
    await _s.load();
  }

  static bool get isEnabled => _s.getBool('appLock', false) && hasPin;

  static bool get hasPin => _s.get('pinHash', '').isNotEmpty;

  static String _generateSalt() {
    final random = Random.secure();

    return base64UrlEncode(List<int>.generate(16, (_) => random.nextInt(256)));
  }

  static Future<String> _deriveHash(String pin, String salt, int iterations) {
    return Isolate.run(() => _pbkdf2Sha256([pin, salt, iterations.toString()]));
  }

  static bool _constantTimeEquals(String a, String b) {
    final left = utf8.encode(a);
    final right = utf8.encode(b);

    final length = max(left.length, right.length);

    var difference = left.length ^ right.length;

    for (var i = 0; i < length; i++) {
      final x = i < left.length ? left[i] : 0;
      final y = i < right.length ? right[i] : 0;

      difference |= x ^ y;
    }

    return difference == 0;
  }

  static Future<void> _storeStrongPin(String pin) async {
    final salt = _generateSalt();

    final hash = await _deriveHash(pin, salt, _iterations);

    final record = [_format, _iterations.toString(), salt, hash].join('|');

    await _s.set('pinHash', record);
    await _s.remove('pinSalt');
  }

  /// تنظیم PIN جدید
  static Future<void> setPin(String pin) async {
    await initialize();

    if (pin.isEmpty || utf8.encode(pin).length > 128) {
      throw ArgumentError('PIN is invalid.');
    }

    await _storeStrongPin(pin);

    await resetFailedAttempts();

    await _s.setBool('appLock', true);
  }

  /// بررسی مدت باقی‌مانده قفل
  static Future<Duration?> getLockRemaining() async {
    await initialize();

    final stored = _s.get(_lockedUntilKey, '');
    final lockedUntil = int.tryParse(stored);

    if (lockedUntil == null) return null;

    final now = _clock().millisecondsSinceEpoch;
    final remaining = lockedUntil - now;

    if (remaining <= 0) {
      await _s.remove(_lockedUntilKey);

      // شمارنده تلاش‌ها حفظ می‌شود.
      // تلاش اشتباه بعدی دوباره قفل ایجاد می‌کند.
      return null;
    }

    return Duration(milliseconds: remaining);
  }

  /// ثبت تلاش ناموفق
  static Future<Duration?> recordFailedAttempt() async {
    await initialize();

    final existingLock = await getLockRemaining();

    if (existingLock != null) {
      return existingLock;
    }

    final current = int.tryParse(_s.get(_attemptsKey, '0')) ?? 0;

    final attempts = min(current + 1, maxFailedAttempts);

    await _s.set(_attemptsKey, attempts.toString());

    if (attempts >= maxFailedAttempts) {
      final until = _clock().add(lockDuration).millisecondsSinceEpoch;

      await _s.set(_lockedUntilKey, until.toString());

      return lockDuration;
    }

    return null;
  }

  /// پاک کردن محدودیت تلاش‌ها پس از احراز هویت موفق
  static Future<void> resetFailedAttempts() async {
    await initialize();

    await _s.remove(_attemptsKey);
    await _s.remove(_lockedUntilKey);
  }

  /// اعتبارسنجی PIN
  static Future<bool> verify(String pin) async {
    await initialize();

    if (pin.isEmpty) return false;

    // جلوگیری از بررسی PIN هنگام فعال بودن قفل
    final remaining = await getLockRemaining();

    if (remaining != null) return false;

    final storedHash = _s.get('pinHash', '');

    if (storedHash.isEmpty) return false;

    // الگوریتم جدید
    if (storedHash.startsWith('$_format|')) {
      final parts = storedHash.split('|');

      if (parts.length != 4) return false;

      final iterations = int.tryParse(parts[1]);

      if (iterations == null ||
          iterations < _iterations ||
          iterations > 2000000) {
        return false;
      }

      try {
        final calculatedHash = await _deriveHash(pin, parts[2], iterations);

        final valid = _constantTimeEquals(calculatedHash, parts[3]);

        if (valid) {
          await resetFailedAttempts();
        }

        return valid;
      } catch (_) {
        return false;
      }
    }

    // مهاجرت خودکار PINهای قدیمی SHA-256
    final oldSalt = _s.get('pinSalt', '');

    if (oldSalt.isEmpty) return false;

    final oldHash = sha256.convert(utf8.encode('$oldSalt:$pin')).toString();

    if (!_constantTimeEquals(oldHash, storedHash)) {
      return false;
    }

    // تبدیل PIN قدیمی به الگوریتم جدید
    await _storeStrongPin(pin);

    await resetFailedAttempts();

    return true;
  }

  /// غیرفعال کردن قفل برنامه
  static Future<void> disable() async {
    await initialize();

    await _s.remove('pinHash');
    await _s.remove('pinSalt');

    await resetFailedAttempts();

    await _s.setBool('appLock', false);
  }
}

/// PBKDF2-HMAC-SHA256
String _pbkdf2Sha256(List<String> args) {
  final pin = args[0];
  final salt = base64Url.decode(args[1]);
  final iterations = int.parse(args[2]);

  if (iterations < 1) {
    throw ArgumentError('Invalid iterations.');
  }

  final hmac = Hmac(sha256, utf8.encode(pin));

  final block = <int>[...salt, 0, 0, 0, 1];

  var u = hmac.convert(block).bytes;
  final result = List<int>.from(u);

  for (var i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;

    for (var j = 0; j < result.length; j++) {
      result[j] ^= u[j];
    }
  }

  return base64UrlEncode(result);
}
