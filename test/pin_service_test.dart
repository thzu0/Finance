import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:finance/security/service/pin_service.dart';
import 'package:finance/security/service/secure_store.dart';

class MemoryPinStorage implements PinStorage {
  final Map<String, String> values = {};

  @override
  Future<void> load() async {}

  @override
  String get(String key, [String fallback = '']) {
    return values[key] ?? fallback;
  }

  @override
  bool getBool(String key, [bool fallback = false]) {
    final value = values[key];

    if (value == null) return fallback;

    return value == 'true';
  }

  @override
  Future<void> set(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> setBool(String key, bool value) async {
    values[key] = value.toString();
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

void main() {
  late MemoryPinStorage storage;
  late DateTime currentTime;

  setUp(() {
    storage = MemoryPinStorage();
    currentTime = DateTime.utc(2026, 12, 24, 12);

    PinService.configureForTesting(storage: storage, clock: () => currentTime);
  });

  tearDown(() {
    PinService.resetTestingConfiguration();
  });

  test('ساخت PIN جدید و اعتبارسنجی صحیح و اشتباه', () async {
    await PinService.setPin('1234');

    expect(PinService.hasPin, isTrue);
    expect(PinService.isEnabled, isTrue);

    final storedHash = storage.get('pinHash');

    expect(storedHash.startsWith('pbkdf2_sha256|'), isTrue);
    expect(storage.get('pinSalt'), isEmpty);

    expect(await PinService.verify('1234'), isTrue);
    expect(await PinService.verify('4321'), isFalse);

    expect(storage.get('pin_failed_attempts'), isEmpty);
  });

  test('پنج تلاش اشتباه باعث قفل ۳۰ ثانیه‌ای می‌شود', () async {
    // استفاده از قالب قدیمی برای اجرای سریع تست تلاش‌های ناموفق
    const pin = '1234';
    const salt = 'YWJjZGVmZ2hpamtsbW5vcA==';

    final oldHash = sha256.convert(utf8.encode('$salt:$pin')).toString();

    storage.values['pinHash'] = oldHash;
    storage.values['pinSalt'] = salt;
    storage.values['appLock'] = 'true';

    for (var attempt = 1; attempt <= 5; attempt++) {
      expect(await PinService.verify('9999'), isFalse);

      final remaining = await PinService.recordFailedAttempt();

      if (attempt < 5) {
        expect(remaining, isNull);
      } else {
        expect(remaining, PinService.lockDuration);
      }
    }

    expect(storage.get('pin_failed_attempts'), '5');

    final remaining = await PinService.getLockRemaining();

    expect(remaining, isNotNull);
    expect(remaining!.inMilliseconds, greaterThan(0));
    expect(
      remaining.inMilliseconds,
      lessThanOrEqualTo(PinService.lockDuration.inMilliseconds),
    );

    // حتی PIN صحیح هنگام قفل موقت پذیرفته نمی‌شود.
    expect(await PinService.verify('1234'), isFalse);

    // گذشت زمان با ساعت آزمایشی، بدون انتظار واقعی
    currentTime = currentTime.add(
      PinService.lockDuration + const Duration(seconds: 1),
    );

    expect(await PinService.getLockRemaining(), isNull);

    // شمارنده تا احراز هویت موفق حفظ می‌شود.
    expect(storage.get('pin_failed_attempts'), '5');

    // PIN صحیح پس از پایان قفل پذیرفته می‌شود.
    // این مرحله همچنین PIN قدیمی را به PBKDF2 مهاجرت می‌دهد.
    expect(await PinService.verify('1234'), isTrue);

    expect(storage.get('pinHash').startsWith('pbkdf2_sha256|'), isTrue);

    expect(storage.get('pinSalt'), isEmpty);
    expect(storage.get('pin_failed_attempts'), isEmpty);
    expect(storage.get('pin_locked_until_ms'), isEmpty);
  });

  test('مهاجرت PIN قدیمی SHA-256 به PBKDF2', () async {
    const pin = '2580';
    const salt = 'c29tZS10ZXN0LXNhbHQ=';

    storage.values['pinHash'] = sha256
        .convert(utf8.encode('$salt:$pin'))
        .toString();

    storage.values['pinSalt'] = salt;
    storage.values['appLock'] = 'true';

    expect(await PinService.verify(pin), isTrue);

    final migratedHash = storage.get('pinHash');

    expect(migratedHash.startsWith('pbkdf2_sha256|'), isTrue);
    expect(storage.get('pinSalt'), isEmpty);

    // PIN باید پس از مهاجرت هم قابل اعتبارسنجی باشد.
    expect(await PinService.verify(pin), isTrue);
  });

  test('اطلاعات PIN خراب باعث پذیرش رمز نمی‌شود', () async {
    storage.values['pinHash'] = 'pbkdf2_sha256|invalid|salt|hash';
    storage.values['appLock'] = 'true';

    expect(await PinService.verify('1234'), isFalse);
    expect(PinService.isEnabled, isTrue);
  });

  test('غیرفعال‌سازی PIN اطلاعات محدودیت تلاش را هم حذف می‌کند', () async {
    storage.values['pinHash'] = 'test-hash';
    storage.values['pinSalt'] = 'test-salt';
    storage.values['appLock'] = 'true';
    storage.values['pin_failed_attempts'] = '5';
    storage.values['pin_locked_until_ms'] = currentTime
        .add(const Duration(seconds: 30))
        .millisecondsSinceEpoch
        .toString();

    await PinService.disable();

    expect(PinService.hasPin, isFalse);
    expect(PinService.isEnabled, isFalse);

    expect(storage.get('pinHash'), isEmpty);
    expect(storage.get('pinSalt'), isEmpty);
    expect(storage.get('pin_failed_attempts'), isEmpty);
    expect(storage.get('pin_locked_until_ms'), isEmpty);
    expect(storage.getBool('appLock'), isFalse);
  });
}
