import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:finance/database/app_database.dart';
import 'package:finance/sms/bank_sms_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';
import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart' as sqlite;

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
    dir = await Directory.systemTemp.createTemp('finance_v3_v4_test');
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

  testWidgets('مهاجرت دیتابیس نسخه ۳ به ۴ با حفظ اطلاعات و ایندکس یکتا', (
    tester,
  ) async {
    // --------------------------------------------------
    // ۱. ساخت دیتابیس مستقل با ساختار فعلی
    // --------------------------------------------------

    final source = AppDatabase.forTesting(NativeDatabase(file));
    activeDatabase = source;

    // ایجاد ساختار تمام جدول‌ها
    await source.select(source.categories).get();

    // --------------------------------------------------
    // ۲. درج اطلاعات آزمایشی در پنج جدول
    // --------------------------------------------------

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

    await source
        .into(source.transactions)
        .insert(
          TransactionsCompanion.insert(
            amount: 250000,
            categoryId: foodId,
            date: DateTime.utc(2025, 2, 10),
            note: const Value('خرید آزمایشی'),
            type: 'expense',
            source: const Value('sms'),
            bankName: const Value('بانک آزمایشی'),
            accountLast4: const Value('1234'),
            balanceAfterRial: const Value(5000000),
            smsId: const Value('test-sms-001'),
          ),
        );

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

    final oldNotificationDate = DateTime.utc(2025, 2, 12);

    await source
        .into(source.notifications)
        .insert(
          NotificationsCompanion.insert(
            title: 'هشدار بودجه',
            body: 'به سقف بودجه نزدیک شده‌اید',
            type: 'budget',
            payload: const Value('{"budgetId":1}'),
            isRead: const Value(true),
            createdAt: oldNotificationDate,
          ),
        );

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

    // اطمینان از درج اطلاعات اولیه
    expect(await source.select(source.categories).get(), hasLength(2));
    expect(await source.select(source.transactions).get(), hasLength(2));
    expect(await source.select(source.budgets).get(), hasLength(1));
    expect(await source.select(source.notifications).get(), hasLength(1));
    expect(await source.select(source.unparsedSmsMessages).get(), hasLength(1));

    // بستن دیتابیس قبل از شبیه‌سازی نسخه ۳
    await source.close();
    activeDatabase = null;

    // --------------------------------------------------
    // ۳. شبیه‌سازی ساختار قدیمی نسخه ۳
    //
    // فقط جدول notifications به ساختار قبلی برمی‌گردد.
    // سایر جدول‌ها در نسخه ۳ و ۴ یکسان هستند.
    // --------------------------------------------------

    final rawDb = sqlite.sqlite3.open(file.path);

    try {
      rawDb.execute('BEGIN IMMEDIATE TRANSACTION;');

      rawDb.execute('DROP INDEX IF EXISTS notifications_dedupe_key;');

      rawDb.execute('''
          CREATE TABLE notifications_v3 (
            id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            body TEXT NOT NULL,
            type TEXT NOT NULL,
            payload TEXT,
            is_read BOOLEAN NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
          );
        ''');

      rawDb.execute('''
          INSERT INTO notifications_v3 (
            id,
            title,
            body,
            type,
            payload,
            is_read,
            created_at
          )
          SELECT
            id,
            title,
            body,
            type,
            payload,
            is_read,
            created_at
          FROM notifications;
        ''');

      rawDb.execute('DROP TABLE notifications;');

      rawDb.execute('ALTER TABLE notifications_v3 RENAME TO notifications;');

      rawDb.execute('PRAGMA user_version = 3;');

      rawDb.execute('COMMIT;');
    } catch (_) {
      try {
        rawDb.execute('ROLLBACK;');
      } catch (_) {}

      rethrow;
    } finally {
      rawDb.dispose();
    }

    // بررسی نسخه اولیه
    final checkOldDb = sqlite.sqlite3.open(file.path);

    try {
      final version = checkOldDb.select('PRAGMA user_version;');

      expect(version.first['user_version'], 3);

      final columns = checkOldDb.select("PRAGMA table_info('notifications');");

      final names = columns.map((row) => row['name']).toSet();

      expect(names.contains('dedupe_key'), isFalse);
      expect(names.contains('delivery_status'), isFalse);
    } finally {
      checkOldDb.dispose();
    }

    // --------------------------------------------------
    // ۴. بازکردن دیتابیس با نسخه ۴ برنامه
    // --------------------------------------------------

    final upgraded = AppDatabase.forTesting(NativeDatabase(file));
    activeDatabase = upgraded;

    // اولین Query باعث اجرای Migration می‌شود.
    final categories = await upgraded.select(upgraded.categories).get();

    // --------------------------------------------------
    // ۵. بررسی نسخه دیتابیس
    // --------------------------------------------------

    final versionRows = await upgraded
        .customSelect('PRAGMA user_version;')
        .get();

    expect(versionRows.single.read<int>('user_version'), 4);

    // --------------------------------------------------
    // ۶. بررسی ستون‌ها و ایندکس جدید
    // --------------------------------------------------

    final columnRows = await upgraded
        .customSelect("PRAGMA table_info('notifications');")
        .get();

    final columnNames = columnRows
        .map((row) => row.read<String>('name'))
        .toSet();

    expect(columnNames.contains('dedupe_key'), isTrue);
    expect(columnNames.contains('delivery_status'), isTrue);

    final indexRows = await upgraded
        .customSelect(
          "SELECT sql FROM sqlite_master "
          "WHERE type = 'index' "
          "AND name = 'notifications_dedupe_key';",
        )
        .get();

    expect(indexRows, hasLength(1));

    expect(
      indexRows.single.read<String>('sql').toUpperCase(),
      contains('UNIQUE'),
    );

    // --------------------------------------------------
    // ۷. بررسی حفظ اطلاعات قبلی
    // --------------------------------------------------

    final transactions = await upgraded.select(upgraded.transactions).get();

    final budgets = await upgraded.select(upgraded.budgets).get();

    final notifications = await upgraded.select(upgraded.notifications).get();

    final unparsed = await upgraded.select(upgraded.unparsedSmsMessages).get();

    expect(categories, hasLength(2));
    expect(transactions, hasLength(2));
    expect(budgets, hasLength(1));
    expect(notifications, hasLength(1));
    expect(unparsed, hasLength(1));

    final smsTransaction = transactions.singleWhere(
      (item) => item.smsId == 'test-sms-001',
    );

    expect(smsTransaction.amount, 250000);
    expect(smsTransaction.note, 'خرید آزمایشی');
    expect(smsTransaction.source, 'sms');
    expect(smsTransaction.bankName, 'بانک آزمایشی');
    expect(smsTransaction.accountLast4, '1234');
    expect(smsTransaction.balanceAfterRial, 5000000);

    final manualTransaction = transactions.singleWhere(
      (item) => item.source == 'manual',
    );

    expect(manualTransaction.amount, 8000000);
    expect(manualTransaction.smsId, isNull);

    expect(budgets.single.categoryId, foodId);
    expect(budgets.single.amount, 3000000);

    final oldNotification = notifications.single;

    expect(oldNotification.title, 'هشدار بودجه');
    expect(oldNotification.body, 'به سقف بودجه نزدیک شده‌اید');
    expect(oldNotification.type, 'budget');
    expect(oldNotification.payload, '{"budgetId":1}');
    expect(oldNotification.isRead, isTrue);
    expect(
      oldNotification.createdAt.millisecondsSinceEpoch,
      oldNotificationDate.millisecondsSinceEpoch,
    );

    // رکورد قدیمی باید کلید NULL و وضعیت sent داشته باشد.
    expect(oldNotification.dedupeKey, isNull);
    expect(oldNotification.deliveryStatus, 'sent');

    expect(unparsed.single.smsId, 'test-unparsed-001');
    expect(unparsed.single.body, 'پیامک آزمایشی پردازش‌نشده');

    // --------------------------------------------------
    // ۸. آزمایش یکتایی dedupeKey
    // --------------------------------------------------

    final uniqueEvent = NotificationsCompanion.insert(
      title: 'رویداد آزمایشی',
      body: 'تست جلوگیری از تکرار',
      type: 'budget',
      dedupeKey: const Value('test-budget-event-001'),
      deliveryStatus: const Value('pending'),
      createdAt: DateTime.utc(2025, 3, 1),
    );

    await upgraded.into(upgraded.notifications).insert(uniqueEvent);

    // درج دوباره همان کلید باید با خطا مواجه شود.
    await expectLater(
      upgraded.into(upgraded.notifications).insert(uniqueEvent),
      throwsA(anything),
    );

    final allNotifications = await upgraded
        .select(upgraded.notifications)
        .get();

    expect(allNotifications, hasLength(2));

    final pendingEvent = allNotifications.singleWhere(
      (item) => item.dedupeKey == 'test-budget-event-001',
    );

    expect(pendingEvent.deliveryStatus, 'pending');

    // چند رکورد NULL باید مجاز باشند.
    await upgraded
        .into(upgraded.notifications)
        .insert(
          NotificationsCompanion.insert(
            title: 'اعلان بدون شناسه',
            body: 'تست NULL',
            type: 'system',
            createdAt: DateTime.utc(2025, 3, 2),
          ),
        );

    expect(await upgraded.select(upgraded.notifications).get(), hasLength(3));
  });

  testWidgets('حذف پیامک‌های تجزیه‌نشده قدیمی بدون حذف تراکنش‌ها', (
    tester,
  ) async {
    // دیتابیس مستقل برای تست
    final testDb = AppDatabase.forTesting(NativeDatabase(file));
    activeDatabase = testDb;

    final now = DateTime.utc(2026, 12, 20, 12);
    final cutoff = now.subtract(const Duration(days: 30));

    // ساخت دسته‌بندی برای تراکنش آزمایشی
    final categoryId = await testDb
        .into(testDb.categories)
        .insert(
          CategoriesCompanion.insert(
            name: 'تست',
            icon: 'wallet',
            color: '#123456',
            type: 'expense',
          ),
        );

    // ثبت تراکنش؛ نباید تحت تأثیر پاک‌سازی قرار بگیرد.
    await testDb
        .into(testDb.transactions)
        .insert(
          TransactionsCompanion.insert(
            amount: 500000,
            categoryId: categoryId,
            date: now,
            type: 'expense',
            note: const Value('تراکنش باید باقی بماند'),
          ),
        );

    // پیامک قدیمی‌تر از ۳۰ روز
    await testDb
        .into(testDb.unparsedSmsMessages)
        .insert(
          UnparsedSmsMessagesCompanion.insert(
            smsId: 'expired-sms',
            sender: 'BANK_TEST',
            body: 'پیامک قدیمی',
            receivedAt: cutoff.subtract(const Duration(days: 1)),
          ),
        );

    // پیامک دقیقاً در مرز ۳۰ روز
    await testDb
        .into(testDb.unparsedSmsMessages)
        .insert(
          UnparsedSmsMessagesCompanion.insert(
            smsId: 'boundary-sms',
            sender: 'BANK_TEST',
            body: 'پیامک مرزی',
            receivedAt: cutoff,
          ),
        );

    // پیامک جدید
    await testDb
        .into(testDb.unparsedSmsMessages)
        .insert(
          UnparsedSmsMessagesCompanion.insert(
            smsId: 'recent-sms',
            sender: 'BANK_TEST',
            body: 'پیامک جدید',
            receivedAt: now.subtract(const Duration(days: 5)),
          ),
        );

    expect(await testDb.select(testDb.unparsedSmsMessages).get(), hasLength(3));

    // اجرای پاک‌سازی فقط روی دیتابیس آزمایشی
    final deleted = await cleanupExpiredUnparsedSms(
      now: now,
      databaseOverride: testDb,
    );

    expect(deleted, 1);

    // فقط پیامک قدیمی حذف شده است.
    final remaining = await testDb.select(testDb.unparsedSmsMessages).get();

    expect(remaining, hasLength(2));

    expect(remaining.map((sms) => sms.smsId).toSet(), {
      'boundary-sms',
      'recent-sms',
    });

    // تراکنش اصلی دست‌نخورده باقی مانده است.
    final transactions = await testDb.select(testDb.transactions).get();

    expect(transactions, hasLength(1));
    expect(transactions.single.amount, 500000);
    expect(transactions.single.note, 'تراکنش باید باقی بماند');
  });
}
