import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:finance/security/service/secure_store.dart';
import 'package:finance/database/sqlcipher_migration.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Categories,
    Transactions,
    Budgets,
    Notifications,
    UnparsedSmsMessages,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(transactions, transactions.source);
        await m.addColumn(transactions, transactions.bankName);
        await m.addColumn(transactions, transactions.accountLast4);
        await m.addColumn(transactions, transactions.balanceAfterRial);
        await m.addColumn(transactions, transactions.smsId);

        await m.createIndex(transactionsSmsId);

        await customStatement(
          "UPDATE transactions SET source = "
          "CASE WHEN note LIKE 'پیامک%' THEN 'sms' ELSE 'manual' END",
        );
      }

      if (from < 3) {
        await m.createTable(unparsedSmsMessages);
      }
    },
  );
}

String _escapeKey(String source) => source.replaceAll("'", "''");

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();

    final file = File(p.join(dbFolder.path, 'finance.sqlite'));

    // دریافت کلید ثابت دیتابیس از Secure Storage
    final key = await SecureStore.instance.getOrCreateDbKey();

    // مهاجرت SQLite قدیمی به SQLCipher
    // این مرحله قبل از باز شدن اتصال Drift اجرا می‌شود.
    await SqlCipherMigration.migrateIfNeeded(databaseFile: file, key: key);

    // باز کردن دیتابیس با SQLCipher
    return NativeDatabase.createInBackground(
      file,

      // بارگذاری SQLCipher در ایزوله دیتابیس
      isolateSetup: () async {
        if (Platform.isAndroid) {
          sqlite_open.open.overrideFor(
            sqlite_open.OperatingSystem.android,
            openCipherOnAndroid,
          );
        }
      },

      // اعمال کلید و بررسی صحت اتصال
      setup: (rawDb) {
        final cipherVersion = rawDb.select('PRAGMA cipher_version;');

        if (cipherVersion.isEmpty) {
          throw StateError('SQLCipher is not loaded correctly!');
        }

        rawDb.execute("PRAGMA key = '${_escapeKey(key)}';");

        // بررسی دسترسی واقعی به ساختار دیتابیس
        rawDb.select('SELECT count(*) FROM sqlite_master;');
      },
    );
  });
}
