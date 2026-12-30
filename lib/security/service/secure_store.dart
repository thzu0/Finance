import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// رابط ذخیره‌سازی مورد استفاده سرویس PIN.
/// در تست‌ها می‌توان از ذخیره‌سازی حافظه‌ای استفاده کرد.
abstract interface class PinStorage {
  Future<void> load();

  String get(String key, [String fallback = '']);

  bool getBool(String key, [bool fallback = false]);

  Future<void> set(String key, String value);

  Future<void> setBool(String key, bool value);

  Future<void> remove(String key);
}

class SecureStore implements PinStorage {
  SecureStore._();

  static final SecureStore instance = SecureStore._();

  // در خطای رمزگشایی، اطلاعات خودکار پاک نشوند.
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
  );

  static const String _databaseKey = 'db_key';

  static const List<String> keys = [
    'pinHash',
    'pinSalt',
    'appLock',
    // برای پاک‌سازی احتمالی کلید قدیمی نگه داشته شده است.
    // تنظیم واقعی بیومتریک در AppSettings ذخیره می‌شود.
    'biometric',
    'card_number',
    'card_holder',
    'card_expiry',
    'card_bank',
    _databaseKey,
    'pin_failed_attempts',
    'pin_locked_until_ms',
    'noxa_trial_bank_sms_started_at_ms',
    'noxa_trial_monthly_insights_started_at_ms',
    'noxa_installation_id',
  ];

  final Map<String, String> _cache = {};

  bool _loaded = false;

  Future<void>? _loadFuture;
  Future<String>? _dbKeyFuture;

  /// بارگذاری اطلاعات ذخیره‌شده از Secure Storage
  @override
  Future<void> load() {
    if (_loaded) {
      return Future<void>.value();
    }

    return _loadFuture ??= _loadFromStorage();
  }

  Future<void> _loadFromStorage() async {
    final loadedValues = <String, String>{};

    try {
      for (final key in keys) {
        final value = await _storage.read(key: key);

        if (value != null) {
          loadedValues[key] = value;
        }
      }

      _cache
        ..clear()
        ..addAll(loadedValues);

      _loaded = true;
    } catch (_) {
      _cache.clear();
      _loaded = false;
      _loadFuture = null;
      rethrow;
    }
  }

  /// خواندن مقدار از کش
  @override
  String get(String key, [String fallback = '']) {
    return _cache[key] ?? fallback;
  }

  @override
  bool getBool(String key, [bool fallback = false]) {
    final value = _cache[key];

    if (value == null) {
      return fallback;
    }

    return value == 'true';
  }

  /// ذخیره مقدار
  @override
  Future<void> set(String key, String value) async {
    await load();

    await _storage.write(key: key, value: value);

    _cache[key] = value;
  }

  @override
  Future<void> setBool(String key, bool value) {
    return set(key, value.toString());
  }

  /// حذف یک مقدار
  @override
  Future<void> remove(String key) async {
    await load();

    await _storage.delete(key: key);

    _cache.remove(key);
  }

  /// حذف اطلاعات حساس کاربر، بدون حذف کلید دیتابیس
  Future<void> clearAll() async {
    await load();

    for (final key in keys) {
      // Feature trial timestamps survive a user-data reset so the free
      // trial cannot be restarted by clearing the app's local profile.
      if (key == _databaseKey ||
          key == 'noxa_installation_id' ||
          key == 'noxa_trial_bank_sms_started_at_ms' ||
          key == 'noxa_trial_monthly_insights_started_at_ms') {
        continue;
      }

      await remove(key);
    }
  }


  /// Stable random identifier used only to look up this installation's
  /// billing entitlement. A store receipt is still required to grant access.
  Future<String> getOrCreateInstallationId() async {
    await load();
    const key = 'noxa_installation_id';
    final existing = get(key);
    if (existing.isNotEmpty) return existing;

    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final id = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    await set(key, id);
    return id;
  }

  /// دریافت کلید دیتابیس
  Future<String> getOrCreateDbKey() {
    return _dbKeyFuture ??= _createDbKey();
  }

  Future<String> _createDbKey() async {
    try {
      await load();

      final existing = get(_databaseKey);

      if (existing.isNotEmpty) {
        return existing;
      }

      await _ensureSafeToCreateKey();

      // تولید ۲۵۶ بیت تصادفی رمزنگارانه
      final random = Random.secure();

      final keyBytes = List<int>.generate(32, (_) => random.nextInt(256));

      final newKey = base64UrlEncode(keyBytes);

      // فقط بعد از ذخیره موفق، کلید قابل استفاده خواهد بود.
      await set(_databaseKey, newKey);

      return newKey;
    } catch (_) {
      _dbKeyFuture = null;
      rethrow;
    }
  }

  /// اگر دیتابیس رمزگذاری‌شده است ولی کلیدش وجود ندارد،
  /// هرگز کلید جدید نساز؛ چون اطلاعات قبلی غیرقابل‌دسترسی می‌شوند.
  Future<void> _ensureSafeToCreateKey() async {
    final dir = await getApplicationDocumentsDirectory();
    final db = File(p.join(dir.path, 'finance.sqlite'));

    if (await db.exists() && await db.length() > 0) {
      final header = await db
          .openRead(0, 16)
          .fold<List<int>>(<int>[], (all, chunk) => all..addAll(chunk));

      // فقط دیتابیس SQLite معمولی اجازه مهاجرت دارد.
      if (latin1.decode(header) == 'SQLite format 3\u0000') {
        return;
      }

      throw StateError('Database key is missing.');
    }

    // اگر فایل اصلی وجود ندارد اما فایل موقت مهاجرت هست،
    // بدون کلید قبلی نباید عملیات بازیابی را آغاز کنیم.
    final temp = File('${db.path}.encrypted.tmp');

    if (await temp.exists()) {
      throw StateError('Database key is missing.');
    }
  }
}
