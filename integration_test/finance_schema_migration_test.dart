import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:finance/database/app_database.dart';
import 'package:finance/database/sqlcipher_migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';
import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart' as sqlite;

const testKey = 'finance-schema-test-key';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late File file;
  AppDatabase? testDatabase;

  setUpAll(() {
    sqlite_open.open.overrideFor(
      sqlite_open.OperatingSystem.android,
      openCipherOnAndroid,
    );
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('finance_schema_migration');

    file = File('${dir.path}/finance.sqlite');
  });

  tearDown(() async {
    if (testDatabase != null) {
      await testDatabase!.close();
      testDatabase = null;
    }

    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('مهاجرت ساختار واقعی پنج جدول Finance به SQLCipher', (_) async {
    // ۱. ساخت دیتابیس مستقل با ساختار واقعی Drift
    final source = AppDatabase.forTesting(NativeDatabase(file));

    testDatabase = source;

    // اولین Query باعث ایجاد ساختار دیتابیس می‌شود.
    await source.select(source.categories).get();

    // ۲. درج دسته‌بندی‌ها
    final foodId = await source
        .into(source.categories)
        .insert(
          CategoriesCompanion.insert(
            name: 'خوراک',
            icon: 'restaurant',
            color: '#FF6B6B',
            type: 'expense',
          ),
        );

    final salaryId = await source
        .into(source.categories)
        .insert(
          CategoriesCompanion.insert(
            name: 'حقوق',
            icon: 'wallet',
            color: '#1FBF8F',
            type: 'income',
          ),
        );

    // ۳. درج تراکنش پیامکی
    await source
        .into(source.transactions)
        .insert(
          TransactionsCompanion.insert(
            amount: 250000,
            categoryId: foodId,
            date: DateTime.utc(2025, 2, 10),
            note: const Value('خرید آزمایشی فارسی'),
            type: 'expense',
            source: const Value('sms'),
            bankName: const Value('بانک آزمایشی'),
            accountLast4: const Value('1234'),
            balanceAfterRial: const Value(5000000),
            smsId: const Value('test-sms-001'),
          ),
        );

    // ۴. درج تراکنش دستی
    await source
        .into(source.transactions)
        .insert(
          TransactionsCompanion.insert(
            amount: 8000000,
            categoryId: salaryId,
            date: DateTime.utc(2025, 2, 11),
            note: const Value('حقوق ماهانه'),
            type: 'income',
            source: const Value('manual'),
          ),
        );

    // ۵. درج بودجه
    await source
        .into(source.budgets)
        .insert(
          BudgetsCompanion.insert(
            categoryId: Value(foodId),
            amount: 3000000,
            period: 'month',
            startDate: DateTime.utc(2025, 2, 1),
            endDate: Value(DateTime.utc(2025, 2, 28)),
          ),
        );

    // ۶. درج اعلان
    await source
        .into(source.notifications)
        .insert(
          NotificationsCompanion.insert(
            title: 'هشدار بودجه',
            body: 'به سقف بودجه نزدیک شده‌اید',
            type: 'budget',
            payload: const Value('{"budgetId":1}'),
            isRead: const Value(true),
            createdAt: DateTime.utc(2025, 2, 12),
          ),
        );

    // ۷. درج پیامک پردازش‌نشده
    await source
        .into(source.unparsedSmsMessages)
        .insert(
          UnparsedSmsMessagesCompanion.insert(
            smsId: 'test-unparsed-001',
            sender: 'BANK_TEST',
            body: 'پیامک آزمایشی پردازش‌نشده',
            receivedAt: DateTime.utc(2025, 2, 13),
          ),
        );

    // قبل از مهاجرت تعداد رکوردها را بررسی می‌کنیم.
    expect(await source.select(source.categories).get(), hasLength(2));

    expect(await source.select(source.transactions).get(), hasLength(2));

    expect(await source.select(source.budgets).get(), hasLength(1));

    expect(await source.select(source.notifications).get(), hasLength(1));

    expect(await source.select(source.unparsedSmsMessages).get(), hasLength(1));

    // ۸. بستن اتصال SQLite معمولی
    await source.close();
    testDatabase = null;

    // ۹. اجرای مهاجرت به SQLCipher
    await SqlCipherMigration.migrateIfNeeded(databaseFile: file, key: testKey);

    expect(file.existsSync(), isTrue);
    expect(File('${file.path}.plaintext.bak').existsSync(), isFalse);

    expect(File('${file.path}.encrypted.tmp').existsSync(), isFalse);

    // ۱۰. بررسی اینکه بدون کلید قابل خواندن نیست.
    final noKeyDb = sqlite.sqlite3.open(file.path);

    try {
      expect(
        () => noKeyDb.select('SELECT * FROM sqlite_master;'),
        throwsA(anything),
      );
    } finally {
      noKeyDb.dispose();
    }

    // ۱۱. باز کردن دوباره دیتابیس با کلید SQLCipher
    final encrypted = AppDatabase.forTesting(
      NativeDatabase(
        file,
        setup: (rawDb) {
          rawDb.execute("PRAGMA key = '$testKey';");

          rawDb.select('SELECT count(*) FROM sqlite_master;');
        },
      ),
    );

    testDatabase = encrypted;

    // ۱۲. بررسی پنج جدول
    final categories = await encrypted.select(encrypted.categories).get();

    final transactions = await encrypted.select(encrypted.transactions).get();

    final budgets = await encrypted.select(encrypted.budgets).get();

    final notifications = await encrypted.select(encrypted.notifications).get();

    final unparsed = await encrypted
        .select(encrypted.unparsedSmsMessages)
        .get();

    expect(categories, hasLength(2));
    expect(transactions, hasLength(2));
    expect(budgets, hasLength(1));
    expect(notifications, hasLength(1));
    expect(unparsed, hasLength(1));

    // ۱۳. بررسی محتوای تراکنش پیامکی
    final smsTransaction = transactions.singleWhere(
      (item) => item.smsId == 'test-sms-001',
    );

    expect(smsTransaction.amount, 250000);
    expect(smsTransaction.note, 'خرید آزمایشی فارسی');
    expect(smsTransaction.source, 'sms');
    expect(smsTransaction.bankName, 'بانک آزمایشی');
    expect(smsTransaction.accountLast4, '1234');
    expect(smsTransaction.balanceAfterRial, 5000000);
    expect(smsTransaction.categoryId, foodId);

    // ۱۴. بررسی تراکنش دستی
    final manualTransaction = transactions.singleWhere(
      (item) => item.source == 'manual',
    );

    expect(manualTransaction.amount, 8000000);
    expect(manualTransaction.smsId == null, isTrue);

    // ۱۵. بررسی بودجه و ارتباط دسته‌بندی
    expect(budgets.single.categoryId, foodId);
    expect(budgets.single.amount, 3000000);

    // ۱۶. بررسی اعلان
    expect(notifications.single.title, 'هشدار بودجه');
    expect(notifications.single.isRead, isTrue);

    // ۱۷. بررسی پیامک پردازش‌نشده
    expect(unparsed.single.smsId, 'test-unparsed-001');
    expect(unparsed.single.body, 'پیامک آزمایشی پردازش‌نشده');

    // ۱۸. بررسی ایندکس یکتای SMS
    final indexes = await encrypted
        .customSelect(
          "SELECT sql FROM sqlite_master "
          "WHERE type = 'index' "
          "AND name = 'transactions_sms_id';",
        )
        .get();

    expect(indexes, hasLength(1));

    expect(
      indexes.single.read<String>('sql').toUpperCase(),
      contains('UNIQUE'),
    );

    // ۱۹. بررسی سلامت ارتباط‌های Foreign Key
    final foreignKeyErrors = await encrypted
        .customSelect('PRAGMA foreign_key_check;')
        .get();

    expect(foreignKeyErrors, isEmpty);

    // ۲۰. بررسی نسخه دیتابیس
    final version = await encrypted.customSelect('PRAGMA user_version;').get();

    expect(version.single.read<int>('user_version'), 3);
  });
}
