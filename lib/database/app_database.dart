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

  /// فقط برای ساخت دیتابیس مستقل در تست‌ها.
  AppDatabase.forTesting(QueryExecutor executor) : super(executor);

  @override
  int get schemaVersion => 4;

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

      // Migration نسخه ۴:
      // اضافه شدن شناسه یکتای رویداد و وضعیت ارسال اعلان‌ها.
      // Migration نسخه ۴
      if (from < 4) {
        await customStatement(
          'ALTER TABLE notifications ADD COLUMN dedupe_key TEXT',
        );

        await customStatement(
          "ALTER TABLE notifications "
          "ADD COLUMN delivery_status TEXT NOT NULL DEFAULT 'sent'",
        );

        await customStatement(
          'CREATE UNIQUE INDEX IF NOT EXISTS '
          'notifications_dedupe_key ON notifications (dedupe_key)',
        );
      }
    },
  );
}

String _escapeKey(String source) => source.replaceAll("'", "''");

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();

    final file = File(p.join(dbFolder.path, 'finance.sqlite'));

    final key = await SecureStore.instance.getOrCreateDbKey();

    await SqlCipherMigration.migrateIfNeeded(databaseFile: file, key: key);

    return NativeDatabase.createInBackground(
      file,
      isolateSetup: () async {
        if (Platform.isAndroid) {
          sqlite_open.open.overrideFor(
            sqlite_open.OperatingSystem.android,
            openCipherOnAndroid,
          );
        }
      },
      setup: (rawDb) {
        final cipherVersion = rawDb.select('PRAGMA cipher_version;');

        if (cipherVersion.isEmpty) {
          throw StateError('SQLCipher is not loaded correctly!');
        }

        rawDb.execute("PRAGMA key = '${_escapeKey(key)}';");

        rawDb.select('SELECT count(*) FROM sqlite_master;');
      },
    );
  });
}
