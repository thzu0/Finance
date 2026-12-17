import 'dart:io';

import 'package:finance/database/sqlcipher_migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

const key = 'test-key-only';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late File file;
  late File backup;
  late File temp;

  setUpAll(() {
    open.overrideFor(OperatingSystem.android, openCipherOnAndroid);
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('migration_test');
    file = File('${dir.path}/test.sqlite');
    backup = File('${file.path}.plaintext.bak');
    temp = File('${file.path}.encrypted.tmp');
  });

  tearDown(() async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });

  void createPlaintext() {
    final db = sqlite3.open(file.path);

    db.execute('CREATE TABLE tx(id INTEGER PRIMARY KEY, note TEXT);');
    db.execute('CREATE INDEX tx_note ON tx(note);');

    for (var i = 0; i < 500; i++) {
      db.execute('INSERT INTO tx(note) VALUES (?);', ['تراکنش $i']);
    }

    db.execute('PRAGMA user_version = 3;');
    db.execute('PRAGMA application_id = 42;');
    db.dispose();
  }

  void expectData() {
    final db = sqlite3.open(file.path);

    try {
      db.execute("PRAGMA key = '$key';");

      final rows = db.select('SELECT note FROM tx ORDER BY id;');

      expect(rows.length, 500);

      for (var i = 0; i < 500; i++) {
        expect(rows[i]['note'], 'تراکنش $i');
      }

      expect(db.select('PRAGMA user_version;').first.values.first, 3);

      expect(db.select('PRAGMA application_id;').first.values.first, 42);

      expect(
        db.select("SELECT name FROM sqlite_master WHERE name = 'tx_note';"),
        isNotEmpty,
      );
    } finally {
      db.dispose();
    }
  }

  Future<void> migrate([String k = key]) {
    return SqlCipherMigration.migrateIfNeeded(databaseFile: file, key: k);
  }

  testWidgets('داده‌ها منتقل و بکاپ حذف می‌شود', (_) async {
    createPlaintext();

    await migrate();

    expectData();
    expect(backup.existsSync(), isFalse);
    expect(temp.existsSync(), isFalse);

    final noKey = sqlite3.open(file.path);

    try {
      expect(() => noKey.select('SELECT * FROM tx;'), throwsA(anything));
    } finally {
      noKey.dispose();
    }

    // اجرای دوباره نباید چیزی را خراب کند.
    await migrate();
    expectData();
  });

  testWidgets('قطع بعد از تغییر نام فایل اصلی', (_) async {
    createPlaintext();

    final plain = await file.readAsBytes();

    await migrate();

    await file.rename(temp.path);
    await backup.writeAsBytes(plain);

    await migrate();

    expectData();
    expect(backup.existsSync(), isFalse);
  });

  testWidgets('فایل موقت خراب است', (_) async {
    createPlaintext();

    await file.rename(backup.path);
    await temp.writeAsString('broken');

    await migrate();

    expectData();
    expect(backup.existsSync(), isFalse);
  });

  testWidgets('کلید اشتباه چیزی را تغییر نمی‌دهد', (_) async {
    createPlaintext();

    await migrate();

    final before = await file.readAsBytes();

    await expectLater(migrate('wrong-key'), throwsA(anything));

    expect(await file.readAsBytes(), before);
  });

  testWidgets('دو مهاجرت هم‌زمان', (_) async {
    createPlaintext();

    await Future.wait([migrate(), migrate()]);

    expectData();
  });

  testWidgets('فایل اصلی خراب است و بکاپ سالم باید حفظ شود', (_) async {
    createPlaintext();

    final original = await file.readAsBytes();

    await backup.writeAsBytes(original);
    await file.writeAsBytes(List<int>.filled(1024, 0));

    final backupBefore = await backup.readAsBytes();

    await expectLater(migrate(), throwsA(anything));

    // فایل بکاپ نباید در اثر خطا حذف یا تغییر کند.
    expect(await backup.readAsBytes(), orderedEquals(backupBefore));

    // فایل خراب اصلی نیز نباید بی‌اجازه بازنویسی شود.
    expect(await file.readAsBytes(), orderedEquals(List<int>.filled(1024, 0)));
  });

  testWidgets('فایل رمزگذاری‌شده سالم همراه بکاپ قدیمی', (_) async {
    createPlaintext();

    final original = await file.readAsBytes();

    await migrate();

    expectData();

    // شبیه‌سازی توقف برنامه قبل از پاک کردن بکاپ
    await backup.writeAsBytes(original);

    await migrate();

    expectData();
    expect(backup.existsSync(), isFalse);
  });
  testWidgets('فایل اصلی ناقص است و از بکاپ سالم بازیابی می‌شود', (_) async {
    createPlaintext();

    final original = await file.readAsBytes();

    await backup.writeAsBytes(original);

    // شبیه‌سازی فایل اصلی ناقص
    await file.writeAsBytes(List<int>.filled(128, 0));

    await migrate();

    // اطلاعات باید از بکاپ بازیابی و رمزگذاری شوند.
    expectData();

    expect(backup.existsSync(), isFalse);
    expect(temp.existsSync(), isFalse);

    // فایل خراب قبلی باید در قرنطینه باقی مانده باشد.
    expect(File('${file.path}.incomplete').existsSync(), isTrue);
  });
  testWidgets('کلید اشتباه هنگام بازیابی، فایل‌ها را حفظ می‌کند', (_) async {
    createPlaintext();

    final original = await file.readAsBytes();

    await migrate();

    // شبیه‌سازی توقف بعد از تولید دیتابیس رمزگذاری‌شده
    await file.rename(temp.path);
    await backup.writeAsBytes(original);

    final tempBefore = await temp.readAsBytes();

    await expectLater(migrate('wrong-key'), throwsA(anything));

    expect(file.existsSync(), isFalse);
    expect(backup.existsSync(), isTrue);
    expect(temp.existsSync(), isTrue);

    expect(await temp.readAsBytes(), orderedEquals(tempBefore));

    final backupDb = sqlite3.open(backup.path);

    try {
      expect(
        backupDb.select('SELECT COUNT(*) FROM tx;').first.values.first,
        500,
      );
    } finally {
      backupDb.dispose();
    }
  });
  testWidgets('فایل موقت بدون بکاپ حفظ می‌شود', (_) async {
    final suspiciousData = List<int>.generate(1024, (i) => i % 251);

    await temp.writeAsBytes(suspiciousData);

    await expectLater(migrate(), throwsA(anything));

    expect(file.existsSync(), isFalse);
    expect(backup.existsSync(), isFalse);
    expect(temp.existsSync(), isTrue);

    expect(await temp.readAsBytes(), orderedEquals(suspiciousData));
  });
}
