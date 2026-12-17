import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStore {
  SecureStore._();

  static final SecureStore instance = SecureStore._();

  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions());

  static const List<String> keys = [
    'pinHash',
    'pinSalt',
    'appLock',
    'card_number',
    'card_holder',
    'card_expiry',
    'card_bank',
    'db_key',

    // مدیریت تلاش‌های ناموفق PIN
    'pin_failed_attempts',
    'pin_locked_until_ms',
  ];

  final Map<String, String> _cache = {};

  bool _loaded = false;

  Future<void>? _loadFuture;
  Future<String>? _dbKeyFuture;

  /// بارگذاری اطلاعات ذخیره‌شده از Secure Storage
  Future<void> load() {
    if (_loaded) {
      return Future<void>.value();
    }

    return _loadFuture ??= _loadFromStorage();
  }

  Future<void> _loadFromStorage() async {
    try {
      for (final key in keys) {
        final value = await _storage.read(key: key);

        if (value != null) {
          _cache[key] = value;
        }
      }

      _loaded = true;
    } catch (_) {
      _loadFuture = null;
      rethrow;
    }
  }

  /// خواندن مقدار از کش
  String get(String key, [String fallback = '']) {
    return _cache[key] ?? fallback;
  }

  bool getBool(String key, [bool fallback = false]) {
    final value = _cache[key];

    if (value == null) {
      return fallback;
    }

    return value == 'true';
  }

  /// ذخیره مقدار
  Future<void> set(String key, String value) async {
    await load();

    await _storage.write(key: key, value: value);

    _cache[key] = value;
  }

  Future<void> setBool(String key, bool value) {
    return set(key, value.toString());
  }

  /// حذف یک مقدار
  Future<void> remove(String key) async {
    await load();

    await _storage.delete(key: key);

    _cache.remove(key);
  }

  /// حذف اطلاعات حساس کاربر، بدون حذف کلید دیتابیس
  static const String _databaseKey = 'db_key';

  Future<void> clearAll() async {
    await load();

    for (final key in keys) {
      if (key == _databaseKey) continue;

      await remove(key);
    }
  }

  /// دریافت کلید دیتابیس
  Future<String> getOrCreateDbKey() {
    return _dbKeyFuture ??= _createDbKey();
  }

  Future<String> _createDbKey() async {
    try {
      await load();

      final existing = get('db_key', '');

      if (existing.isNotEmpty) {
        return existing;
      }

      final random = Random.secure();

      final keyBytes = List<int>.generate(32, (_) => random.nextInt(256));

      final newKey = base64UrlEncode(keyBytes);

      await set('db_key', newKey);

      return newKey;
    } catch (_) {
      _dbKeyFuture = null;
      rethrow;
    }
  }
}
