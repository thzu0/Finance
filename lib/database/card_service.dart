import 'package:flutter/foundation.dart';

import 'package:finance/database/app_setting.dart';
import 'package:finance/security/service/secure_store.dart';

class CardService {
  CardService._();

  static final CardService instance = CardService._();

  final SecureStore _secure = SecureStore.instance;
  final AppSettings _settings = AppSettings.instance;

  bool _initialized = false;
  Future<void>? _initializeFuture;

  static const Map<String, String> _legacyKeys = {
    'card_number': 'card_number',
    'card_holder': 'card_holder',
    'card_expiry': 'card_expiry',
    'card_bank': 'card_bank',
  };

  /// راه‌اندازی سرویس و مهاجرت اطلاعات قدیمی
  Future<void> initialize() {
    if (_initialized) {
      return Future<void>.value();
    }

    return _initializeFuture ??= _initializeInternal();
  }

  Future<void> _initializeInternal() async {
    try {
      // ابتدا هر دو محل ذخیره‌سازی بارگذاری شوند.
      await _settings.load();
      await _secure.load();

      // انتقال اطلاعات کارت قدیمی
      await _migrateLegacyCard();

      _initialized = true;
    } catch (_) {
      _initializeFuture = null;
      rethrow;
    }
  }

  /// انتقال اطلاعات کارت از settings.json به Secure Storage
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
        // در صورت اختلاف، هیچ اطلاعاتی حذف نمی‌شود.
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

  // ذخیره کارت
  Future<void> saveCard({
    required String number,
    required String holderName,
    required String expiry,
    required String bankName,
  }) async {
    await initialize();

    await _secure.set('card_number', number);
    await _secure.set('card_holder', holderName);
    await _secure.set('card_expiry', expiry);
    await _secure.set('card_bank', bankName);

    // اطلاعات جدید با موفقیت ذخیره شده‌اند.
    // نسخه‌های قدیمی پاک شوند.
    for (final key in _legacyKeys.keys) {
      await _settings.remove(key);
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

    await _secure.remove('card_number');
    await _secure.remove('card_holder');
    await _secure.remove('card_expiry');
    await _secure.remove('card_bank');

    // حذف نسخه‌های قدیمی احتمالی
    for (final key in _legacyKeys.keys) {
      await _settings.remove(key);
    }

    await setSmsParsing(false);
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
