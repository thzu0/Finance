import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:finance/database/app_database.dart';
import 'package:finance/database/seed_categories.dart';
import 'package:finance/sms/bank_sms_parser.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemorySmsSettings implements SmsSettingsStore {
  final Map<String, int> values = {};
  int writes = 0;

  @override
  int getInt(String key, int fallback) => values[key] ?? fallback;

  @override
  Future<void> setBalanceAnchor({
    required int timestamp,
    required int balanceRial,
  }) async {
    values['sms_bal_ts'] = timestamp;
    values['sms_bal_rial'] = balanceRial;
    writes++;
  }
}

class _FailOnceSmsSettings extends _MemorySmsSettings {
  bool shouldFailTimestamp = true;

  @override
  Future<void> setBalanceAnchor({
    required int timestamp,
    required int balanceRial,
  }) async {
    if (shouldFailTimestamp) {
      shouldFailTimestamp = false;
      throw StateError('Simulated atomic settings write failure');
    }
    await super.setBalanceAnchor(
      timestamp: timestamp,
      balanceRial: balanceRial,
    );
  }
}

const _bankSms = '''
j.n.b: *بانک شهر*
پرداخت قسط
برداشت از:700000000002
مبلغ:63,740,000ريال
موجودي:605,840,156 ريال
1405/07/5 13:03:18
''';

const _accountlessSms = '''
بلو
واریز پول
کاربر عزیز، 20,000,000ریال به حساب شما نشست.
موجودی: 21,848,715 ریال
''';

void main() {
  late AppDatabase db;
  late _MemorySmsSettings settings;

  final receivedAt = DateTime(2026, 10, 1, 9, 30, 15);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.customSelect('SELECT 1').get();
    await seedCategoriesIfEmpty(databaseOverride: db);
    settings = _MemorySmsSettings();
  });

  tearDown(() async {
    await db.close();
  });

  Future<List<Transaction>> readTransactions() =>
      db.select(db.transactions).get();

  group('importSmsForBank with isolated dependencies', () {
    test('دیتابیس آزمایشی بدون تنظیمات آزمایشی رد می‌شود', () async {
      await expectLater(
        importSmsForBank(
          'Bank Shahr',
          _bankSms,
          receivedAt: receivedAt,
          sender: 'bank-shahr',
          databaseOverride: db,
        ),
        throwsArgumentError,
      );

      expect(await readTransactions(), isEmpty);
    });

    test('ثبت پیامک معتبر، جزئیات تراکنش و لنگر موجودی', () async {
      final imported = await importSmsForBank(
        'Bank Shahr',
        _bankSms,
        receivedAt: receivedAt,
        sender: 'bank-shahr',
        databaseOverride: db,
        settingsOverride: settings,
      );

      expect(imported, isTrue);

      final rows = await readTransactions();
      expect(rows, hasLength(1));
      expect(rows.single.amount, 63740000);
      expect(rows.single.type, 'expense');
      expect(rows.single.source, 'sms');
      expect(rows.single.bankName, 'Bank Shahr');
      expect(rows.single.accountLast4, '0002');
      expect(
        rows.single.smsId,
        buildSmsId('bank-shahr', receivedAt, _bankSms),
      );

      expect(
        settings.getInt('sms_bal_ts', 0),
        receivedAt.millisecondsSinceEpoch,
      );
      expect(settings.getInt('sms_bal_rial', 0), 605840156);
      expect(settings.writes, 1);
    });

    test('اجرای دوباره همان پیامک تراکنش تکراری نمی‌سازد', () async {
      final first = await importSmsForBank(
        'Bank Shahr',
        _bankSms,
        receivedAt: receivedAt,
        sender: 'bank-shahr',
        databaseOverride: db,
        settingsOverride: settings,
      );
      final writesAfterFirstImport = settings.writes;

      final second = await importSmsForBank(
        'Bank Shahr',
        _bankSms,
        receivedAt: receivedAt,
        sender: 'bank-shahr',
        databaseOverride: db,
        settingsOverride: settings,
      );

      expect(first, isTrue);
      expect(second, isFalse);
      expect(await readTransactions(), hasLength(1));
      expect(settings.writes, writesAfterFirstImport);
    });

    test('پس از خطای ذخیره اتمیک، اجرای مجدد لنگر را بازیابی می‌کند', () async {
      final flakySettings = _FailOnceSmsSettings();

      await expectLater(
        importSmsForBank(
          'Bank Shahr',
          _bankSms,
          receivedAt: receivedAt,
          sender: 'bank-shahr',
          databaseOverride: db,
          settingsOverride: flakySettings,
        ),
        throwsStateError,
      );

      // تراکنش قبل از خطای تنظیمات ثبت شده و نباید دوباره ساخته شود.
      expect(await readTransactions(), hasLength(1));
      expect(flakySettings.getInt('sms_bal_ts', 0), 0);
      expect(flakySettings.getInt('sms_bal_rial', 0), 0);

      final retried = await importSmsForBank(
        'Bank Shahr',
        _bankSms,
        receivedAt: receivedAt,
        sender: 'bank-shahr',
        databaseOverride: db,
        settingsOverride: flakySettings,
      );

      expect(retried, isFalse);
      expect(await readTransactions(), hasLength(1));
      expect(
        flakySettings.getInt('sms_bal_ts', 0),
        receivedAt.millisecondsSinceEpoch,
      );
      expect(flakySettings.getInt('sms_bal_rial', 0), 605840156);
    });

    test('پیامک مربوط به چهار رقم آخر حساب دیگر رد می‌شود', () async {
      final imported = await importSmsForBank(
        'Bank Shahr',
        _bankSms,
        receivedAt: receivedAt,
        sender: 'bank-shahr',
        accountLast4Filter: '0003',
        databaseOverride: db,
        settingsOverride: settings,
      );

      expect(imported, isFalse);
      expect(await readTransactions(), isEmpty);
      expect(settings.values, isEmpty);
      expect(settings.writes, 0);
    });

    test('پیامک بدون شناسه حساب با وجود فیلتر حساب پذیرفته می‌شود', () async {
      final imported = await importSmsForBank(
        'Blue',
        _accountlessSms,
        receivedAt: receivedAt,
        sender: 'blue-bank',
        accountLast4Filter: '0002',
        databaseOverride: db,
        settingsOverride: settings,
      );

      expect(imported, isTrue);
      final rows = await readTransactions();
      expect(rows, hasLength(1));
      expect(rows.single.accountLast4, isNull);
    });

    test('تراکنش قدیمی بدون smsId دوباره وارد نمی‌شود', () async {
      final category = await (db.select(
        db.categories,
      )..where((c) => c.type.equals('expense'))).getSingle();

      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              amount: 63740000,
              categoryId: category.id,
              date: receivedAt,
              type: 'expense',
              source: const Value('manual'),
              smsId: const Value.absent(),
            ),
          );

      final imported = await importSmsForBank(
        'Bank Shahr',
        _bankSms,
        receivedAt: receivedAt,
        sender: 'bank-shahr',
        databaseOverride: db,
        settingsOverride: settings,
      );

      expect(imported, isFalse);
      expect(await readTransactions(), hasLength(1));
      expect(settings.writes, 0);
    });

    test('ثبت هم‌زمان یک پیامک فقط یک تراکنش می‌سازد', () async {
      final results = await Future.wait([
        importSmsForBank(
          'Bank Shahr',
          _bankSms,
          receivedAt: receivedAt,
          sender: 'bank-shahr',
          databaseOverride: db,
          settingsOverride: settings,
        ),
        importSmsForBank(
          'Bank Shahr',
          _bankSms,
          receivedAt: receivedAt,
          sender: 'bank-shahr',
          databaseOverride: db,
          settingsOverride: settings,
        ),
      ]);

      expect(results.where((value) => value).length, 1);
      expect(await readTransactions(), hasLength(1));
    });

    test('پیامک تراکنشی خراب در جدول جداگانه ذخیره و dedupe می‌شود', () async {
      const invalidSms = 'پرداخت مبلغ: 12,34,567 ریال';
      final received = DateTime.now().subtract(const Duration(days: 1));

      final first = await importSmsForBank(
        'Bank Shahr',
        invalidSms,
        receivedAt: received,
        sender: 'bank-shahr',
        databaseOverride: db,
        settingsOverride: settings,
      );
      final second = await importSmsForBank(
        'Bank Shahr',
        invalidSms,
        receivedAt: received,
        sender: 'bank-shahr',
        databaseOverride: db,
        settingsOverride: settings,
      );

      expect(first, isFalse);
      expect(second, isFalse);
      expect(await readTransactions(), isEmpty);
      expect(
        await db.select(db.unparsedSmsMessages).get(),
        hasLength(1),
      );
      expect(settings.writes, 0);
    });

    test('پیامک خراب قدیمی‌تر از ۳۰ روز ذخیره نمی‌شود', () async {
      const invalidSms = 'پرداخت مبلغ: 12,34,567 ریال';
      final received = DateTime.now().subtract(const Duration(days: 31));

      await importSmsForBank(
        'Bank Shahr',
        invalidSms,
        receivedAt: received,
        sender: 'bank-shahr',
        databaseOverride: db,
        settingsOverride: settings,
      );

      expect(await db.select(db.unparsedSmsMessages).get(), isEmpty);
    });
  });
}
