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

const testKey = 'finance-legacy-v1-test-key';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late File file;
  AppDatabase? database;

  setUpAll(() {
    sqlite_open.open.overrideFor(
      sqlite_open.OperatingSystem.android,
      openCipherOnAndroid,
    );
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('finance_legacy_v1');

    file = File('${dir.path}/finance.sqlite');
  });

  tearDown(() async {
    if (database != null) {
      await database!.close();
      database = null;
    }

    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('مهاجرت دیتابیس نسخه ۱ به نسخه ۳ همراه با SQLCipher', (_) async {
    // ------------------------------------------------
    // مرحله اول: ساخت دیتابیس مستقل با Drift
    // ------------------------------------------------

    final initial = AppDatabase.forTesting(NativeDatabase(file));

    database = initial;

    // ایجاد جدول‌ها و ساختار فعلی
    await initial.select(initial.categories).get();

    final foodId = await initial
        .into(initial.categories)
        .insert(
          CategoriesCompanion.insert(
            name: 'خوراک',
            icon: 'restaurant',
            color: '#FF6B6B',
            type: 'expense',
          ),
        );

    final salaryId = await initial
        .into(initial.categories)
        .insert(
          CategoriesCompanion.insert(
            name: 'حقوق',
            icon: 'wallet',
            color: '#1FBF8F',
            type: 'income',
          ),
        );

    // تراکنش پیامکی قدیمی
    await initial
        .into(initial.transactions)
        .insert(
          TransactionsCompanion.insert(
            amount: 250000,
            categoryId: foodId,
            date: DateTime.utc(2025, 2, 10),
            note: const Value('پیامک خرید آزمایشی'),
            type: 'expense',
          ),
        );

    // تراکنش دستی قدیمی
    await initial
        .into(initial.transactions)
        .insert(
          TransactionsCompanion.insert(
            amount: 8000000,
            categoryId: salaryId,
            date: DateTime.utc(2025, 2, 11),
            note: const Value('ثبت دستی حقوق'),
            type: 'income',
          ),
        );

    await initial
        .into(initial.budgets)
        .insert(
          BudgetsCompanion.insert(
            categoryId: Value(foodId),
            amount: 3000000,
            period: 'month',
            startDate: DateTime.utc(2025, 2, 1),
            endDate: Value(DateTime.utc(2025, 2, 28)),
          ),
        );

    await initial
        .into(initial.notifications)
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

    expect(await initial.select(initial.transactions).get(), hasLength(2));

    // بستن دیتابیس پیش از دست‌کاری ساختار قدیمی
    await initial.close();
    database = null;

    // ------------------------------------------------
    // مرحله دوم: شبیه‌سازی ساختار نسخه ۱
    // ------------------------------------------------

    final raw = sqlite.sqlite3.open(file.path);

    try {
      raw.execute('PRAGMA foreign_keys = OFF;');

      // ایندکس و جدول‌هایی که در نسخه‌های بعد اضافه شدند.
      raw.execute('DROP INDEX IF EXISTS transactions_sms_id;');

      raw.execute('DROP TABLE IF EXISTS unparsed_sms_messages;');

      // بازسازی جدول transactions با ستون‌های نسخه ۱
      raw.execute('''
          CREATE TABLE transactions_v1 (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            amount REAL NOT NULL,
            category_id INTEGER NOT NULL
              REFERENCES categories (id),
            date INTEGER NOT NULL,
            note TEXT NOT NULL DEFAULT '',
            type TEXT NOT NULL
          );
        ''');

      raw.execute('''
          INSERT INTO transactions_v1 (
            id,
            amount,
            category_id,
            date,
            note,
            type
          )
          SELECT
            id,
            amount,
            category_id,
            date,
            note,
            type
          FROM transactions;
        ''');

      raw.execute('DROP TABLE transactions;');

      raw.execute('''
          ALTER TABLE transactions_v1
          RENAME TO transactions;
        ''');

      // بازسازی جدول notifications با ساختار واقعی نسخه ۱
      // ستون‌های dedupe_key و delivery_status نباید وجود داشته باشند.

      raw.execute('''
    CREATE TABLE notifications_v1 (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      type TEXT NOT NULL,
      payload TEXT,
      is_read BOOLEAN NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    );
  ''');

      raw.execute('''
    INSERT INTO notifications_v1 (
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

      raw.execute('DROP TABLE notifications;');

      raw.execute('ALTER TABLE notifications_v1 RENAME TO notifications;');

      // معرفی این فایل به‌عنوان دیتابیس نسخه ۱
      raw.execute('PRAGMA user_version = 1;');

      raw.execute('PRAGMA application_id = 42;');

      final integrity = raw.select('PRAGMA integrity_check;');

      expect(integrity.single.values.first, 'ok');

      final columns = raw.select('PRAGMA table_info(transactions);');

      final columnNames = columns.map((row) => row['name']).toSet();

      expect(
        columnNames,
        containsAll(['id', 'amount', 'category_id', 'date', 'note', 'type']),
      );

      expect(columnNames, isNot(contains('sms_id')));
      expect(columnNames, isNot(contains('source')));

      expect(raw.select('PRAGMA user_version;').single.values.first, 1);
    } finally {
      raw.dispose();
    }

    // ------------------------------------------------
    // مرحله سوم: مهاجرت SQLite به SQLCipher
    // ------------------------------------------------

    await SqlCipherMigration.migrateIfNeeded(databaseFile: file, key: testKey);

    expect(file.existsSync(), isTrue);

    expect(File('${file.path}.plaintext.bak').existsSync(), isFalse);

    expect(File('${file.path}.encrypted.tmp').existsSync(), isFalse);

    // دیتابیس رمزگذاری‌شده نباید بدون کلید خوانده شود.
    final noKeyDb = sqlite.sqlite3.open(file.path);

    try {
      expect(
        () => noKeyDb.select('SELECT * FROM sqlite_master;'),
        throwsA(anything),
      );
    } finally {
      noKeyDb.dispose();
    }

    // ------------------------------------------------
    // مرحله چهارم: ارتقای Drift از نسخه ۱ به نسخه ۳
    // ------------------------------------------------

    final upgraded = AppDatabase.forTesting(
      NativeDatabase(
        file,
        setup: (rawDb) {
          if (rawDb.select('PRAGMA cipher_version;').isEmpty) {
            throw StateError('SQLCipher is unavailable.');
          }

          rawDb.execute("PRAGMA key = '$testKey';");

          rawDb.execute('PRAGMA foreign_keys = ON;');

          rawDb.select('SELECT count(*) FROM sqlite_master;');
        },
      ),
    );

    database = upgraded;

    // اولین Query باعث اجرای MigrationStrategy می‌شود.
    final categories = await upgraded.select(upgraded.categories).get();

    final transactions = await upgraded.select(upgraded.transactions).get();

    final budgets = await upgraded.select(upgraded.budgets).get();

    final notifications = await upgraded.select(upgraded.notifications).get();

    final unparsed = await upgraded.select(upgraded.unparsedSmsMessages).get();

    // ------------------------------------------------
    // مرحله پنجم: بررسی حفظ اطلاعات قدیمی
    // ------------------------------------------------

    expect(categories, hasLength(2));
    expect(transactions, hasLength(2));
    expect(budgets, hasLength(1));
    expect(notifications, hasLength(1));

    // جدول جدید باید ساخته شده باشد.
    expect(unparsed, isEmpty);

    final smsTransaction = transactions.singleWhere(
      (item) => item.note.startsWith('پیامک'),
    );

    expect(smsTransaction.source, 'sms');
    expect(smsTransaction.amount, 250000);
    expect(smsTransaction.categoryId, foodId);

    expect(smsTransaction.bankName == null, isTrue);

    expect(smsTransaction.accountLast4 == null, isTrue);

    expect(smsTransaction.balanceAfterRial == null, isTrue);

    expect(smsTransaction.smsId == null, isTrue);

    final manualTransaction = transactions.singleWhere(
      (item) => item.note == 'ثبت دستی حقوق',
    );

    expect(manualTransaction.source, 'manual');
    expect(manualTransaction.amount, 8000000);
    expect(manualTransaction.categoryId, salaryId);

    // بودجه و اعلان نیز باید بدون تغییر باقی مانده باشند.
    expect(budgets.single.amount, 3000000);
    expect(budgets.single.categoryId, foodId);

    expect(notifications.single.title, 'هشدار بودجه');
    expect(notifications.single.isRead, isTrue);

    // ------------------------------------------------
    // مرحله ششم: بررسی ایندکس جدید
    // ------------------------------------------------

    final index = await upgraded
        .customSelect(
          "SELECT sql FROM sqlite_master "
          "WHERE type = 'index' "
          "AND name = 'transactions_sms_id';",
        )
        .get();

    expect(index, hasLength(1));

    expect(index.single.read<String>('sql').toUpperCase(), contains('UNIQUE'));

    // ------------------------------------------------
    // مرحله هفتم: بررسی جدول پیامک‌های پردازش‌نشده
    // ------------------------------------------------

    await upgraded
        .into(upgraded.unparsedSmsMessages)
        .insert(
          UnparsedSmsMessagesCompanion.insert(
            smsId: 'legacy-test-sms',
            sender: 'BANK_TEST',
            body: 'پیامک آزمایشی',
            receivedAt: DateTime.utc(2025, 2, 14),
          ),
        );

    final insertedUnparsed = await upgraded
        .select(upgraded.unparsedSmsMessages)
        .get();

    expect(insertedUnparsed, hasLength(1));

    expect(insertedUnparsed.single.smsId, 'legacy-test-sms');

    // ------------------------------------------------
    // مرحله هشتم: بررسی محدودیت یکتایی SMS
    // ------------------------------------------------

    await upgraded
        .into(upgraded.transactions)
        .insert(
          TransactionsCompanion.insert(
            amount: 100000,
            categoryId: foodId,
            date: DateTime.utc(2025, 2, 15),
            note: const Value('پیامک جدید'),
            type: 'expense',
            source: const Value('sms'),
            smsId: const Value('unique-sms-test'),
          ),
        );

    await expectLater(
      upgraded
          .into(upgraded.transactions)
          .insert(
            TransactionsCompanion.insert(
              amount: 200000,
              categoryId: foodId,
              date: DateTime.utc(2025, 2, 16),
              note: const Value('پیامک تکراری'),
              type: 'expense',
              source: const Value('sms'),
              smsId: const Value('unique-sms-test'),
            ),
          ),
      throwsA(anything),
    );

    // ------------------------------------------------
    // مرحله نهم: بررسی Foreign Key و نسخه دیتابیس
    // ------------------------------------------------

    final foreignKeyErrors = await upgraded
        .customSelect('PRAGMA foreign_key_check;')
        .get();

    expect(foreignKeyErrors, isEmpty);

    final version = await upgraded.customSelect('PRAGMA user_version;').get();

    expect(version.single.read<int>('user_version'), 4);

    final appId = await upgraded.customSelect('PRAGMA application_id;').get();

    expect(appId.single.read<int>('application_id'), 42);
  });
}
