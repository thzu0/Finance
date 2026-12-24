import 'package:flutter_test/flutter_test.dart';

import 'package:finance/database/card_service.dart';
import 'package:finance/security/service/secure_store.dart';

class MemorySecureStorage implements PinStorage {
  final Map<String, String> values = {};

  String? failNextSetKey;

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
    if (failNextSetKey == key) {
      failNextSetKey = null;
      throw StateError('Simulated secure storage failure');
    }

    values[key] = value;
  }

  @override
  Future<void> setBool(String key, bool value) {
    return set(key, value.toString());
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

class MemoryCardSettings implements CardSettingsStore {
  final Map<String, Object> values = {};

  @override
  Future<void> load() async {}

  @override
  T get<T>(String key, T fallback) {
    final value = values[key];

    return value is T ? value : fallback;
  }

  @override
  Future<void> set(String key, Object value) async {
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

void main() {
  late MemorySecureStorage secure;
  late MemoryCardSettings settings;
  late CardService service;

  setUp(() {
    secure = MemorySecureStorage();
    settings = MemoryCardSettings();

    service = CardService.forTesting(secure: secure, settings: settings);
  });

  test('ذخیره و بازیابی اطلاعات کارت', () async {
    await service.initialize();

    await service.saveCard(
      number: '6037991234567890',
      holderName: 'Test User',
      expiry: '12/08',
      bankName: 'Test Bank',
    );

    expect(service.hasCard(), isTrue);

    expect(service.getCard(), {
      'number': '6037991234567890',
      'holderName': 'Test User',
      'expiry': '12/08',
      'bankName': 'Test Bank',
    });

    expect(secure.values['card_number'], '6037991234567890');

    expect(secure.values['card_holder'], 'Test User');
  });

  test('مهاجرت اطلاعات قدیمی کارت به Secure Storage', () async {
    settings.values.addAll({
      'card_number': '6037991111222233',
      'card_holder': 'Legacy User',
      'card_expiry': '10/09',
      'card_bank': 'Legacy Bank',
    });

    await service.initialize();

    expect(service.getCard(), {
      'number': '6037991111222233',
      'holderName': 'Legacy User',
      'expiry': '10/09',
      'bankName': 'Legacy Bank',
    });

    // نسخه قدیمی فقط پس از انتقال موفق حذف می‌شود.
    expect(settings.values.containsKey('card_number'), isFalse);
    expect(settings.values.containsKey('card_holder'), isFalse);
    expect(settings.values.containsKey('card_expiry'), isFalse);
    expect(settings.values.containsKey('card_bank'), isFalse);
  });

  test(
    'در تعارض اطلاعات امن و قدیمی، هیچ‌کدام بی‌اجازه حذف نمی‌شوند',
    () async {
      secure.values['card_number'] = '6037999999000011';

      settings.values.addAll({
        'card_number': '6037991111222233',
        'card_holder': 'Legacy User',
        'card_expiry': '10/09',
        'card_bank': 'Legacy Bank',
      });

      await service.initialize();

      // مقدار امن قبلی نباید بازنویسی شود.
      expect(secure.get('card_number'), '6037999999000011');

      // مقدار متعارض قدیمی باید حفظ شود.
      expect(settings.get<String>('card_number', ''), '6037991111222233');

      // سایر فیلدهای بدون تعارض باید مهاجرت کنند.
      expect(secure.get('card_holder'), 'Legacy User');

      expect(settings.values.containsKey('card_holder'), isFalse);
    },
  );

  test(
    'در شکست ذخیره کارت جدید، اطلاعات کارت قبلی بازگردانده می‌شوند',
    () async {
      secure.values.addAll({
        'card_number': '6037991111222233',
        'card_holder': 'Old User',
        'card_expiry': '10/09',
        'card_bank': 'Old Bank',
      });

      await service.initialize();

      // ذخیره در فیلد سوم عمداً شکست می‌خورد.
      secure.failNextSetKey = 'card_expiry';

      await expectLater(
        service.saveCard(
          number: '6037999999000011',
          holderName: 'New User',
          expiry: '11/10',
          bankName: 'New Bank',
        ),
        throwsA(isA<StateError>()),
      );

      // اطلاعات قبلی باید کامل باقی بمانند.
      expect(service.getCard(), {
        'number': '6037991111222233',
        'holderName': 'Old User',
        'expiry': '10/09',
        'bankName': 'Old Bank',
      });
    },
  );

  test('حذف کارت، اطلاعات قدیمی و تنظیمات SMS', () async {
    await service.initialize();

    await service.saveCard(
      number: '6037991234567890',
      holderName: 'Test User',
      expiry: '12/08',
      bankName: 'Test Bank',
    );

    await service.setSmsParsing(true);

    // شبیه‌سازی باقی‌ماندن اطلاعات قدیمی
    settings.values['card_number'] = 'legacy-number';

    await service.deleteCard();

    expect(service.hasCard(), isFalse);

    expect(service.getCard(), {
      'number': '',
      'holderName': '',
      'expiry': '',
      'bankName': '',
    });

    expect(service.isSmsParsingEnabled(), isFalse);

    for (final key in [
      'card_number',
      'card_holder',
      'card_expiry',
      'card_bank',
    ]) {
      expect(secure.values.containsKey(key), isFalse);
      expect(settings.values.containsKey(key), isFalse);
    }
  });
}
