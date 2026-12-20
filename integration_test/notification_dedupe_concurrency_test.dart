import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value, InsertMode;
import 'package:drift/native.dart';
import 'package:finance/database/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';
import 'package:sqlite3/open.dart' as sqlite_open;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqlite_open.open.overrideFor(
      sqlite_open.OperatingSystem.android,
      openCipherOnAndroid,
    );
  });

  late Directory dir;
  late File file;
  AppDatabase? db1;
  AppDatabase? db2;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('notification_dedupe');
    file = File('${dir.path}/finance.sqlite');

    db1 = AppDatabase.forTesting(NativeDatabase(file));
    await db1!.select(db1!.notifications).get();

    db2 = AppDatabase.forTesting(NativeDatabase(file));
    await db2!.select(db2!.notifications).get();
  });

  tearDown(() async {
    await db2?.close();
    await db1?.close();

    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('دو اتصال هم‌زمان فقط یک اعلان ثبت می‌کنند', (tester) async {
    final barrier = Completer<void>();
    var ready = 0;

    final companion = NotificationsCompanion.insert(
      title: 'هشدار بودجه',
      body: 'تست ثبت هم‌زمان',
      type: 'budget',
      payload: const Value('budget:test:80'),
      dedupeKey: const Value('budget:test:80'),
      deliveryStatus: const Value('pending'),
      createdAt: DateTime.now(),
    );

    Future<int> insertFrom(AppDatabase db) async {
      ready++;

      if (ready == 2) {
        barrier.complete();
      }

      await barrier.future;

      return db
          .into(db.notifications)
          .insert(companion, mode: InsertMode.insertOrIgnore);
    }

    await Future.wait([insertFrom(db1!), insertFrom(db2!)]);

    final rows = await db1!.select(db1!.notifications).get();

    final matching = rows
        .where((row) => row.dedupeKey == 'budget:test:80')
        .toList();

    expect(matching, hasLength(1));
    expect(matching.single.deliveryStatus, 'pending');
    expect(matching.single.type, 'budget');
  });
}
