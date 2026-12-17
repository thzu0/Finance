import 'dart:io';

import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';

class SqlCipherMigration {
  SqlCipherMigration._();

  static const _lockWaitTimeout = Duration(minutes: 5);
  static const _lockRetryDelay = Duration(milliseconds: 50);
  static const _minimumDatabaseSize = 512;

  static String _escape(String value) => value.replaceAll("'", "''");

  /// مهاجرت دیتابیس SQLite معمولی به SQLCipher
  static Future<void> migrateIfNeeded({
    required File databaseFile,
    required String key,
  }) async {
    if (key.isEmpty) {
      throw StateError('Database encryption key is empty!');
    }

    if (Platform.isAndroid) {
      sqlite_open.open.overrideFor(
        sqlite_open.OperatingSystem.android,
        openCipherOnAndroid,
      );
    }

    // دیتابیس مستقل برای قفل مهاجرت
    final lockFile = File('${databaseFile.path}.migration_lock.sqlite');

    await lockFile.parent.create(recursive: true);

    final stopwatch = Stopwatch()..start();

    while (stopwatch.elapsed < _lockWaitTimeout) {
      final lockDb = sqlite.sqlite3.open(lockFile.path);

      var transactionStarted = false;
      var busy = false;

      try {
        lockDb.execute('PRAGMA busy_timeout = 0;');

        try {
          lockDb.execute('BEGIN EXCLUSIVE;');
          transactionStarted = true;
        } on sqlite.SqliteException catch (error) {
          if (error.resultCode != 5) {
            rethrow;
          }

          busy = true;
        }

        if (transactionStarted) {
          await _migrate(databaseFile, key);

          lockDb.execute('COMMIT;');
          transactionStarted = false;

          return;
        }
      } finally {
        if (transactionStarted) {
          try {
            lockDb.execute('ROLLBACK;');
          } catch (_) {
            // خطای Rollback نباید خطای اصلی را پنهان کند.
          }
        }

        lockDb.dispose();
      }

      if (busy) {
        await Future<void>.delayed(_lockRetryDelay);
      }
    }

    throw StateError('Could not acquire migration lock within 5 minutes.');
  }

  static Future<void> _migrate(File databaseFile, String key) async {
    final backupFile = File('${databaseFile.path}.plaintext.bak');

    final tempFile = File('${databaseFile.path}.encrypted.tmp');

    await _recoverInterruptedMigration(
      databaseFile: databaseFile,
      backupFile: backupFile,
      tempFile: tempFile,
      key: key,
    );

    if (!await databaseFile.exists()) {
      return;
    }

    if (await databaseFile.length() == 0) {
      if (await backupFile.exists()) {
        throw StateError('Database is empty but a backup exists.');
      }

      return;
    }

    // دیتابیس اصلی از قبل رمزگذاری شده است.
    if (!await _isPlaintext(databaseFile)) {
      _verifyEncrypted(databaseFile, key);

      // اگر بکاپ باقی مانده، فقط بعد از بررسی تطابق حذف شود.
      if (await backupFile.exists()) {
        _verifyPlaintext(backupFile);

        _verifyExportMatches(backupFile, databaseFile, key);

        await _deleteDatabaseFiles(backupFile);
      }

      return;
    }

    // دیتابیس معمولی باید کاملاً سالم باشد.
    _verifyPlaintext(databaseFile);

    if (await backupFile.exists()) {
      throw StateError('Plaintext backup already exists. Migration stopped.');
    }

    // فایل موقت قدیمی را بدون حذف اطلاعات احتمالی قرنطینه می‌کنیم.
    if (await tempFile.exists()) {
      await _quarantineDatabaseFiles(tempFile, label: 'stale');
    }

    _export(databaseFile, tempFile, key);

    _verifyEncrypted(tempFile, key);

    // فقط تعداد رکوردها کافی نیست؛ ساختار و محتوای جدول‌ها هم مقایسه می‌شود.
    _verifyExportMatches(databaseFile, tempFile, key);

    // فایل اصلی و فایل‌های جانبی آن پس از checkpoint آماده جابه‌جایی‌اند.
    await _deleteDatabaseSidecars(databaseFile);

    await databaseFile.rename(backupFile.path);

    try {
      await _deleteDatabaseSidecars(tempFile);

      await tempFile.rename(databaseFile.path);
    } catch (_) {
      // اگر جایگزینی انجام نشد، بکاپ اصلی را برگردان.
      if (!await databaseFile.exists() && await backupFile.exists()) {
        await backupFile.rename(databaseFile.path);
      }

      rethrow;
    }

    try {
      _verifyEncrypted(databaseFile, key);

      _verifyExportMatches(backupFile, databaseFile, key);
    } catch (_) {
      // نسخه جدید را حفظ می‌کنیم تا امکان بررسی بعدی وجود داشته باشد.
      if (await databaseFile.exists()) {
        await _quarantineDatabaseFiles(databaseFile, label: 'failed');
      }

      // بکاپ فقط پس از اعتبارسنجی کامل نسخه جدید کنار گذاشته می‌شود.
      if (await backupFile.exists()) {
        await _deleteDatabaseSidecars(backupFile);
        await backupFile.rename(databaseFile.path);
      }

      rethrow;
    }

    // فقط پس از تأیید دیتابیس رمزگذاری‌شده، بکاپ حذف می‌شود.
    await _deleteDatabaseFiles(backupFile);
  }

  /// بازیابی ایمن پس از توقف ناگهانی برنامه
  static Future<void> _recoverInterruptedMigration({
    required File databaseFile,
    required File backupFile,
    required File tempFile,
    required String key,
  }) async {
    // اگر فایل اصلی به‌وضوح ناقص باشد و بکاپ وجود داشته باشد،
    // ابتدا بکاپ را اعتبارسنجی می‌کنیم.
    if (await databaseFile.exists() &&
        await backupFile.exists() &&
        await databaseFile.length() < _minimumDatabaseSize) {
      _verifyPlaintext(backupFile);

      // فایل ناقص را حذف نمی‌کنیم؛ برای بررسی احتمالی نگه می‌داریم.
      await _quarantineDatabaseFiles(databaseFile, label: 'incomplete');
    }

    if (await databaseFile.exists()) {
      // اگر فایل اصلی بزرگ‌تر از حداقل اندازه است و باز نمی‌شود،
      // نمی‌توان خرابی را از اشتباه بودن کلید تشخیص داد.
      // بنابراین فایل‌ها دست‌نخورده باقی می‌مانند.
      return;
    }

    if (!await backupFile.exists()) {
      if (await tempFile.exists()) {
        throw StateError('Temporary database exists without backup.');
      }

      return;
    }

    // بکاپ باید یک دیتابیس SQLite سالم و خوانا باشد.
    _verifyPlaintext(backupFile);

    if (await tempFile.exists()) {
      final tempLength = await tempFile.length();

      if (tempLength < _minimumDatabaseSize) {
        // فایل بسیار کوچک، یک خروجی ناقص است.
        // آن را نگه می‌داریم و از بکاپ سالم استفاده می‌کنیم.
        await _quarantineDatabaseFiles(tempFile, label: 'incomplete');
      } else {
        // خطای اعتبارسنجی این فایل باعث حذف آن نمی‌شود.
        // ممکن است کلید اشتباه باشد.
        _verifyEncrypted(tempFile, key);

        _verifyExportMatches(backupFile, tempFile, key);

        await _deleteDatabaseSidecars(tempFile);

        await tempFile.rename(databaseFile.path);

        // بکاپ را حذف نمی‌کنیم؛ مرحله بعد آن را دوباره بررسی می‌کند.
        return;
      }
    }

    // فایل اصلی وجود ندارد و بکاپ سالم است.
    // ابتدا فایل‌های جانبی را پس از checkpoint تخلیه می‌کنیم.
    await _deleteDatabaseSidecars(backupFile);

    await backupFile.rename(databaseFile.path);
  }

  /// بررسی هدر SQLite معمولی
  static Future<bool> _isPlaintext(File file) async {
    if (!await file.exists()) {
      return false;
    }

    final handle = await file.open();

    try {
      final header = await handle.read(16);

      return String.fromCharCodes(header) == 'SQLite format 3\u0000';
    } finally {
      await handle.close();
    }
  }

  /// اعتبارسنجی دیتابیس SQLite معمولی
  static void _verifyPlaintext(File file) {
    if (!file.existsSync() || file.lengthSync() < _minimumDatabaseSize) {
      throw StateError('Plaintext database is missing or incomplete.');
    }

    final handle = file.openSync();

    List<int> header;

    try {
      header = handle.readSync(16);
    } finally {
      handle.closeSync();
    }

    if (String.fromCharCodes(header) != 'SQLite format 3\u0000') {
      throw StateError('Backup is not a plaintext SQLite database.');
    }

    final db = sqlite.sqlite3.open(file.path);

    try {
      final result = db.select('PRAGMA integrity_check;');

      if (result.length != 1 || result.first.values.first != 'ok') {
        throw StateError('Plaintext database integrity check failed.');
      }

      _checkpoint(db);
    } finally {
      db.dispose();
    }
  }

  static void _export(File source, File target, String key) {
    final db = sqlite.sqlite3.open(source.path);

    try {
      if (db.select('PRAGMA cipher_version;').isEmpty) {
        throw StateError('SQLCipher is not loaded correctly!');
      }

      final userVersion =
          db.select('PRAGMA user_version;').first.values.first as int;

      final applicationId =
          db.select('PRAGMA application_id;').first.values.first as int;

      _checkpoint(db);

      db.execute(
        "ATTACH DATABASE '${_escape(target.path)}' "
        "AS encrypted KEY '${_escape(key)}';",
      );

      try {
        db.select("SELECT sqlcipher_export('encrypted');");

        db.execute('PRAGMA encrypted.user_version = $userVersion;');

        db.execute('PRAGMA encrypted.application_id = $applicationId;');

        _compareDatabaseContents(db);
      } finally {
        db.execute('DETACH DATABASE encrypted;');
      }
    } finally {
      db.dispose();
    }
  }

  /// مقایسه ساختار، تعداد ردیف‌ها و محتوای جدول‌ها
  static void _compareDatabaseContents(sqlite.Database db) {
    final sourceSchema = db.select(
      "SELECT type, name, tbl_name, sql "
      "FROM main.sqlite_master "
      "WHERE name NOT LIKE 'sqlite_%' AND sql IS NOT NULL "
      "ORDER BY type, name;",
    );

    final encryptedSchema = db.select(
      "SELECT type, name, tbl_name, sql "
      "FROM encrypted.sqlite_master "
      "WHERE name NOT LIKE 'sqlite_%' AND sql IS NOT NULL "
      "ORDER BY type, name;",
    );

    if (sourceSchema.length != encryptedSchema.length) {
      throw StateError('Database schema mismatch after export.');
    }

    const schemaFields = ['type', 'name', 'tbl_name', 'sql'];

    for (var i = 0; i < sourceSchema.length; i++) {
      for (final field in schemaFields) {
        if (sourceSchema[i][field] != encryptedSchema[i][field]) {
          throw StateError('Database schema mismatch after export.');
        }
      }
    }

    final tables = db.select(
      "SELECT name FROM main.sqlite_master "
      "WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' "
      "ORDER BY name;",
    );

    for (final row in tables) {
      final name = (row['name'] as String).replaceAll('"', '""');

      final before = db.select('SELECT count(*) FROM main."$name";');

      final after = db.select('SELECT count(*) FROM encrypted."$name";');

      if (before.first.values.first != after.first.values.first) {
        throw StateError('Row count mismatch after export: $name');
      }

      final sourceOnly = db.select(
        'SELECT * FROM main."$name" '
        'EXCEPT SELECT * FROM encrypted."$name" LIMIT 1;',
      );

      final encryptedOnly = db.select(
        'SELECT * FROM encrypted."$name" '
        'EXCEPT SELECT * FROM main."$name" LIMIT 1;',
      );

      if (sourceOnly.isNotEmpty || encryptedOnly.isNotEmpty) {
        throw StateError('Table content mismatch after export: $name');
      }
    }

    final sourceVersion = db
        .select('PRAGMA main.user_version;')
        .first
        .values
        .first;

    final encryptedVersion = db
        .select('PRAGMA encrypted.user_version;')
        .first
        .values
        .first;

    final sourceApplicationId = db
        .select('PRAGMA main.application_id;')
        .first
        .values
        .first;

    final encryptedApplicationId = db
        .select('PRAGMA encrypted.application_id;')
        .first
        .values
        .first;

    if (sourceVersion != encryptedVersion ||
        sourceApplicationId != encryptedApplicationId) {
      throw StateError('Database metadata mismatch after export.');
    }
  }

  /// بررسی تطابق بکاپ معمولی با دیتابیس رمزگذاری‌شده
  static void _verifyExportMatches(
    File plaintextSource,
    File encryptedTarget,
    String key,
  ) {
    _verifyPlaintext(plaintextSource);

    _verifyEncrypted(encryptedTarget, key);

    final db = sqlite.sqlite3.open(plaintextSource.path);

    try {
      db.execute(
        "ATTACH DATABASE '${_escape(encryptedTarget.path)}' "
        "AS encrypted KEY '${_escape(key)}';",
      );

      try {
        _compareDatabaseContents(db);
      } finally {
        db.execute('DETACH DATABASE encrypted;');
      }
    } finally {
      db.dispose();
    }
  }

  /// اعتبارسنجی دیتابیس رمزگذاری‌شده
  static void _verifyEncrypted(File file, String key) {
    if (!file.existsSync() || file.lengthSync() < _minimumDatabaseSize) {
      throw StateError('Encrypted database is missing or incomplete!');
    }

    final noKeyDb = sqlite.sqlite3.open(file.path);

    var readableWithoutKey = false;

    try {
      noKeyDb.select('SELECT count(*) FROM sqlite_master;');

      readableWithoutKey = true;
    } catch (_) {
      // انتظار داریم بدون کلید خوانده نشود.
    } finally {
      noKeyDb.dispose();
    }

    if (readableWithoutKey) {
      throw StateError('Database is readable without encryption key!');
    }

    final db = sqlite.sqlite3.open(file.path);

    try {
      if (db.select('PRAGMA cipher_version;').isEmpty) {
        throw StateError('SQLCipher is unavailable!');
      }

      db.execute("PRAGMA key = '${_escape(key)}';");

      final result = db.select('PRAGMA integrity_check;');

      if (result.length != 1 || result.first.values.first != 'ok') {
        throw StateError('Database integrity check failed!');
      }

      _checkpoint(db);
    } finally {
      db.dispose();
    }
  }

  /// تخلیه WAL و اطمینان از checkpoint موفق
  static void _checkpoint(sqlite.Database db) {
    final result = db.select('PRAGMA wal_checkpoint(TRUNCATE);');

    if (result.isNotEmpty && result.first.values.first != 0) {
      throw StateError('Database WAL checkpoint failed.');
    }
  }

  /// قرنطینه فایل مشکوک به‌جای حذف آن
  static Future<void> _quarantineDatabaseFiles(
    File file, {
    required String label,
  }) async {
    const suffixes = ['', '-wal', '-shm', '-journal'];

    var index = 0;
    late String targetBase;

    while (true) {
      targetBase =
          '${file.path}.$label'
          '${index == 0 ? '' : '.$index'}';

      var occupied = false;

      for (final suffix in suffixes) {
        if (await File('$targetBase$suffix').exists()) {
          occupied = true;
          break;
        }
      }

      if (!occupied) break;

      index++;
    }

    for (final suffix in suffixes) {
      final source = File('${file.path}$suffix');

      if (await source.exists()) {
        await source.rename('$targetBase$suffix');
      }
    }
  }

  static Future<void> _deleteDatabaseFiles(File file) async {
    await _deleteDatabaseSidecars(file);

    if (await file.exists()) {
      await file.delete();
    }
  }

  static Future<void> _deleteDatabaseSidecars(File file) async {
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final sidecar = File('${file.path}$suffix');

      if (await sidecar.exists()) {
        await sidecar.delete();
      }
    }
  }
}
