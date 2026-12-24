import 'package:flutter/foundation.dart';

import 'package:finance/database/app_setting.dart';
import 'package:finance/security/service/secure_store.dart';

/// رابط تنظیمات برای تست مستقل CardService
abstract interface class CardSettingsStore {
  Future<void> load();

  T get<T>(String key, T fallback);

  Future<void> set(String key, Object value);

  Future<void> remove(String key);
}

/// اتصال تنظیمات واقعی برنامه
class _AppSettingsCardAdapter implements CardSettingsStore {
  _AppSettingsCardAdapter(this._settings);

  final AppSettings _settings;

  @override
  Future<void> load() => _settings.load();

  @override
  T get<T>(String key, T fallback) => _settings.get<T>(key, fallback);

  @override
  Future<void> set(String key, Object value) => _settings.set(key, value);

  @override
  Future<void> remove(String key) => _settings.remove(key);
}

class CardService {
  CardService._({PinStorage? secure, CardSettingsStore? settings})
    : _secure = secure ?? SecureStore.instance,
      _settings = settings ?? _AppSettingsCardAdapter(AppSettings.instance);

  static final CardService instance = CardService._();

  /// ساخت سرویس مستقل برای تست
  @visibleForTesting
  factory CardService.forTesting({
    required PinStorage secure,
    required CardSettingsStore settings,
  }) {
    return CardService._(secure: secure, settings: settings);
  }

  final PinStorage _secure;
  final CardSettingsStore _settings;

  bool _initialized = false;
  Future<void>? _initializeFuture;

  static const Map<String, String> _legacyKeys = {
    'card_number': 'card_number',
    'card_holder': 'card_holder',
    'card_expiry': 'card_expiry',
    'card_bank': 'card_bank',
  };

  static const List<String> _cardKeys = [
    'card_number',
    'card_holder',
    'card_expiry',
    'card_bank',
  ];

  /// راه‌اندازی سرویس و مهاجرت اطلاعات قدیمی
  Future<void> initialize() {
    if (_initialized) {
      return Future<void>.value();
    }

    return _initializeFuture ??= _initializeInternal();
  }

  Future<void> _initializeInternal() async {
    try {
      await _settings.load();
      await _secure.load();

      await _migrateLegacyCard();

      _initialized = true;
    } catch (_) {
      _initializeFuture = null;
      rethrow;
    }
  }

  /// انتقال اطلاعات کارت قدیمی از settings.json به Secure Storage
  Future<void> _migrateLegacyCard() async {
    final conflicts = <String>[];

    for (final entry in _legacyKeys.entries) {
      final legacyKey = entry.key;
      final secureKey = entry.value;

      final oldValue = _settings.get<String>(legacyKey, '');

      if (oldValue.isEmpty) continue;

      final secureValue = _secure.get(secureKey, '');

      // فقط در صورت نبود مقدار امن، مقدار قدیمی منتقل شود.
      if (secureValue.isEmpty) {
        await _secure.set(secureKey, oldValue);
      }

      // تأیید ذخیره موفق قبل از حذف نسخه قدیمی
      final verifiedValue = _secure.get(secureKey, '');

      if (verifiedValue == oldValue) {
        await _settings.remove(legacyKey);
      } else {
        conflicts.add(legacyKey);
      }
    }

    if (conflicts.isNotEmpty) {
      debugPrint('Card migration conflicts: ${conflicts.join(', ')}');

      debugPrint('Legacy card values were preserved for manual review.');
    }
  }

  void _ensureInitialized() {
    if (!_initialized) {
      throw StateError(
        'CardService.initialize() must finish before accessing card data.',
      );
    }
  }

  Map<String, String> _readSecureCard() {
    return {for (final key in _cardKeys) key: _secure.get(key, '')};
  }

  /// بازگرداندن مقادیر قبلی کارت
  Future<void> _restoreSecureCard(Map<String, String> previous) async {
    final failures = <Object>[];

    for (final key in _cardKeys) {
      try {
        final value = previous[key] ?? '';

        if (value.isEmpty) {
          await _secure.remove(key);
        } else {
          await _secure.set(key, value);
        }
      } catch (e) {
        failures.add(e);
      }
    }

    if (failures.isNotEmpty) {
      throw StateError('Card rollback failed for ${failures.length} field(s).');
    }
  }

  /// ذخیره کارت با امکان بازگردانی مقادیر قبلی در صورت خطا
  Future<void> _writeSecureCard(Map<String, String> values) async {
    final previous = _readSecureCard();

    try {
      for (final key in _cardKeys) {
        final value = values[key] ?? '';

        await _secure.set(key, value);

        // بررسی مقدار ذخیره‌شده در کش SecureStore
        if (_secure.get(key, '') != value) {
          throw StateError('Card field verification failed: $key');
        }
      }
    } catch (error, stackTrace) {
      try {
        await _restoreSecureCard(previous);
      } catch (rollbackError, rollbackStack) {
        debugPrint('[CardService] Rollback failed: $rollbackError');
        debugPrintStack(stackTrace: rollbackStack);

        throw StateError(
          'Saving card failed and previous card could not be fully restored.',
        );
      }

      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  // ذخیره کارت
  Future<void> saveCard({
    required String number,
    required String holderName,
    required String expiry,
    required String bankName,
  }) async {
    await initialize();

    final values = {
      'card_number': number,
      'card_holder': holderName,
      'card_expiry': expiry,
      'card_bank': bankName,
    };

    await _writeSecureCard(values);

    // فقط بعد از ذخیره و تأیید همه مقادیر،
    // نسخه‌های قدیمی حذف شوند.
    for (final key in _legacyKeys.keys) {
      try {
        await _settings.remove(key);
      } catch (e) {
        // مقدار امن جدید حفظ شده است.
        // باقی ماندن نسخه قدیمی نباید باعث حذف کارت شود.
        debugPrint('[CardService] Legacy key cleanup failed: $key ($e)');
      }
    }
  }

  // دریافت اطلاعات کارت
  Map<String, String> getCard() {
    _ensureInitialized();

    return {
      'number': _secure.get('card_number', ''),
      'holderName': _secure.get('card_holder', ''),
      'expiry': _secure.get('card_expiry', ''),
      'bankName': _secure.get('card_bank', ''),
    };
  }

  // بررسی وجود کارت
  bool hasCard() {
    _ensureInitialized();

    return _secure.get('card_number', '').isNotEmpty;
  }

  // حذف کارت
  Future<void> deleteCard() async {
    await initialize();

    final previousSecure = _readSecureCard();

    final previousLegacy = {
      for (final key in _legacyKeys.keys) key: _settings.get<String>(key, ''),
    };

    final previousSmsParsing = _settings.get<bool>('sms_parsing', false);

    try {
      // ابتدا SMS غیرفعال شود.
      await _settings.set('sms_parsing', false);

      // نسخه‌های قدیمی قبل از حذف اطلاعات امن پاک شوند.
      for (final key in _legacyKeys.keys) {
        await _settings.remove(key);
      }

      // حذف اطلاعات امن کارت
      for (final key in _cardKeys) {
        await _secure.remove(key);
      }
    } catch (error, stackTrace) {
      final rollbackErrors = <Object>[];

      try {
        await _restoreSecureCard(previousSecure);
      } catch (e) {
        rollbackErrors.add(e);
      }

      for (final entry in previousLegacy.entries) {
        try {
          if (entry.value.isEmpty) {
            await _settings.remove(entry.key);
          } else {
            await _settings.set(entry.key, entry.value);
          }
        } catch (e) {
          rollbackErrors.add(e);
        }
      }

      try {
        await _settings.set('sms_parsing', previousSmsParsing);
      } catch (e) {
        rollbackErrors.add(e);
      }

      if (rollbackErrors.isNotEmpty) {
        throw StateError('Card deletion failed and rollback was incomplete.');
      }

      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  // تنظیمات خواندن پیامک
  bool isSmsParsingEnabled() {
    _ensureInitialized();

    return _settings.get<bool>('sms_parsing', false);
  }

  Future<void> setSmsParsing(bool enabled) async {
    await initialize();

    await _settings.set('sms_parsing', enabled);
  }

  // فرستنده پیامک
  String getSmsSender() {
    _ensureInitialized();

    return _settings.get<String>('sms_sender', '');
  }

  Future<void> setSmsSender(String sender) async {
    await initialize();

    await _settings.set('sms_sender', sender);
  }

  // چهار رقم آخر حساب
  String getSmsAccountLast4() {
    _ensureInitialized();

    return _settings.get<String>('sms_account_last4', '');
  }

  Future<void> setSmsAccountLast4(String last4) async {
    await initialize();

    await _settings.set('sms_account_last4', last4);
  }
}
