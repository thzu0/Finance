import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';

import 'package:finance/database/app_database.dart';
import 'package:finance/database/data_reset.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';
import 'package:sqlite3/open.dart' as sqlite_open;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late File file;
  AppDatabase? activeDatabase;

  setUpAll(() {
    sqlite_open.open.overrideFor(
      sqlite_open.OperatingSystem.android,
      openCipherOnAndroid,
    );
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('finance_reset_test');

    file = File('${dir.path}/finance.sqlite');
  });

  tearDown(() async {
    if (activeDatabase != null) {
      await activeDatabase!.close();
      activeDatabase = null;
    }

    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('بازیابی پاک‌سازی نیمه‌تمام پس از شکست و اجرای مجدد', (
    tester,
  ) async {
    // دیتابیس کاملاً مستقل
    final testDb = AppDatabase.forTesting(NativeDatabase(file));

    activeDatabase = testDb;

    // ایجاد ساختار جدول‌ها
    await testDb.select(testDb.categories).get();

    // ایجاد دسته‌بندی آزمایشی
    final categoryId = await testDb
        .into(testDb.categories)
        .insert(
          CategoriesCompanion.insert(
            name: 'Test category',
            icon: 'wallet',
            color: '#123456',
            type: 'expense',
          ),
        );

    // ثبت تراکنش آزمایشی
    await testDb
        .into(testDb.transactions)
        .insert(
          TransactionsCompanion.insert(
            amount: 500000,
            categoryId: categoryId,
            date: DateTime.utc(2026, 12, 1),
            type: 'expense',
            note: const Value('Test transaction'),
          ),
        );

    // ثبت بودجه آزمایشی
    await testDb
        .into(testDb.budgets)
        .insert(
          BudgetsCompanion.insert(
            categoryId: Value(categoryId),
            amount: 1000000,
            period: 'month',
            startDate: DateTime.utc(2026, 12, 1),
          ),
        );

    // ثبت اعلان آزمایشی
    await testDb
        .into(testDb.notifications)
        .insert(
          NotificationsCompanion.insert(
            title: 'Test',
            body: 'Test notification',
            type: 'system',
            createdAt: DateTime.utc(2026, 12, 1),
          ),
        );

    // ثبت پیامک تجزیه‌نشده آزمایشی
    await testDb
        .into(testDb.unparsedSmsMessages)
        .insert(
          UnparsedSmsMessagesCompanion.insert(
            smsId: 'test-sms',
            sender: 'TEST_BANK',
            body: 'Test unparsed message',
            receivedAt: DateTime.utc(2026, 12, 1),
          ),
        );

    // بررسی اطلاعات اولیه
    expect(await testDb.select(testDb.transactions).get(), hasLength(1));

    expect(await testDb.select(testDb.budgets).get(), hasLength(1));

    expect(await testDb.select(testDb.notifications).get(), hasLength(1));

    expect(await testDb.select(testDb.unparsedSmsMessages).get(), hasLength(1));

    // نشانگر شبیه‌سازی پاک‌سازی نیمه‌تمام
    final marker = File('${dir.path}/finance_data_reset.pending');

    await marker.writeAsString('reset_v1', flush: true);

    // مرحله تنظیمات در تلاش اول عمداً شکست می‌خورد.
    int settingsAttempts = 0;

    Future<void> clearSettings() async {
      settingsAttempts++;

      if (settingsAttempts == 1) {
        throw StateError('Simulated settings failure');
      }
    }

    Future<bool> recover() {
      return recoverPendingDataResetForTesting(
        marker: marker,
        testDatabase: testDb,
        clearSettings: clearSettings,
        clearSecureStorage: () async {},
        cleanupFiles: () async {},
      );
    }

    // تلاش اول باید با خطا تمام شود و نشانگر باقی بماند.
    await expectLater(recover(), throwsA(isA<StateError>()));

    expect(await marker.exists(), isTrue);

    // دیتابیس پاک شده و دسته‌بندی‌های پیش‌فرض ساخته شده‌اند.
    expect(await testDb.select(testDb.transactions).get(), isEmpty);

    expect(await testDb.select(testDb.budgets).get(), isEmpty);

    expect(await testDb.select(testDb.notifications).get(), isEmpty);

    expect(await testDb.select(testDb.unparsedSmsMessages).get(), isEmpty);

    expect(await testDb.select(testDb.categories).get(), isNotEmpty);

    // تلاش دوم باید عملیات را کامل کند.
    final recovered = await recover();

    expect(recovered, isTrue);
    expect(await marker.exists(), isFalse);

    expect(await testDb.select(testDb.transactions).get(), isEmpty);

    expect(await testDb.select(testDb.budgets).get(), isEmpty);

    expect(await testDb.select(testDb.notifications).get(), isEmpty);

    expect(await testDb.select(testDb.unparsedSmsMessages).get(), isEmpty);

    expect(await testDb.select(testDb.categories).get(), isNotEmpty);

    expect(settingsAttempts, 2);
  });
}
