import 'dart:io';

import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:sqlcipher_flutter_libs/sqlcipher_flutter_libs.dart';

class SqlCipherMigration {
  SqlCipherMigration._();

  static String _escape(String value) {
    return value.replaceAll("'", "''");
  }

  /// مهاجرت دیتابیس SQLite معمولی به SQLCipher
  static Future<void> migrateIfNeeded({
    required File databaseFile,
    required String key,
  }) async {
    if (key.isEmpty) {
      throw StateError('Database encryption key is empty!');
    }

    final backupFile = File('${databaseFile.path}.plaintext.bak');

    final tempFile = File('${databaseFile.path}.encrypted.tmp');

    // بارگذاری SQLCipher در Android
    if (Platform.isAndroid) {
      sqlite_open.open.overrideFor(
        sqlite_open.OperatingSystem.android,
        openCipherOnAndroid,
      );
    }

    // بازیابی مهاجرت نیمه‌تمام
    await _recoverInterruptedMigration(
      databaseFile: databaseFile,
      backupFile: backupFile,
      tempFile: tempFile,
      key: key,
    );

    if (!await databaseFile.exists()) {
      if (await tempFile.exists()) {
        throw StateError(
          'An incomplete migration file exists without original database.',
        );
      }

      // دیتابیس جدید است.
      return;
    }

    if (await databaseFile.length() == 0) {
      if (await backupFile.exists()) {
        throw StateError(
          'Database is empty but a backup exists. Recovery required.',
        );
      }

      return;
    }

    late bool isPlaintext;

    final source = sqlite.sqlite3.open(databaseFile.path);

    try {
      // اطمینان از اینکه واقعاً SQLCipher بارگذاری شده
      final cipherVersion = source.select('PRAGMA cipher_version;');

      if (cipherVersion.isEmpty) {
        throw StateError('SQLCipher is not loaded correctly!');
      }

      // تشخیص دیتابیس معمولی
      // دیتابیس رمزگذاری‌شده بدون کلید قابل خواندن نیست.
      try {
        source.select('SELECT count(*) FROM sqlite_master;');

        isPlaintext = true;
      } catch (_) {
        isPlaintext = false;
      }

      if (isPlaintext) {
        // جلوگیری از بازنویسی بکاپ قبلی
        if (await backupFile.exists()) {
          throw StateError(
            'Plaintext backup already exists. Migration stopped.',
          );
        }

        // حذف فایل موقت باقی‌مانده از اجرای ناموفق قبلی
        await _deleteDatabaseFiles(tempFile);

        // ذخیره نسخه اسکیمای قبلی
        final userVersion =
            source.select('PRAGMA user_version;').first.values.first as int;

        final applicationId =
            source.select('PRAGMA application_id;').first.values.first as int;

        // انتقال داده‌های احتمالی WAL به فایل اصلی
        final checkpoint = source.select('PRAGMA wal_checkpoint(TRUNCATE);');

        if (checkpoint.isNotEmpty) {
          final busy = checkpoint.first.values.first;

          if (busy is num && busy != 0) {
            throw StateError(
              'Database is busy. Close all database connections and retry.',
            );
          }
        }

        // اتصال دیتابیس جدید با کلید رمزگذاری
        source.execute(
          "ATTACH DATABASE '${_escape(tempFile.path)}' "
          "AS encrypted KEY '${_escape(key)}';",
        );

        try {
          // انتقال کامل اطلاعات به دیتابیس رمزگذاری‌شده
          source.select("SELECT sqlcipher_export('encrypted');");

          // sqlcipher_export این دو مقدار را منتقل نمی‌کند.
          source.execute('PRAGMA encrypted.user_version = $userVersion;');

          source.execute('PRAGMA encrypted.application_id = $applicationId;');
        } finally {
          source.execute('DETACH DATABASE encrypted;');
        }
      }
    } finally {
      source.dispose();
    }

    // اگر دیتابیس از قبل رمزگذاری شده، کلید را بررسی کن.
    if (!isPlaintext) {
      _verifyEncrypted(databaseFile, key, checkIntegrity: true);

      return;
    }

    // بررسی صحت فایل جدید قبل از جایگزینی
    _verifyEncrypted(tempFile, key, checkIntegrity: true);

    // حذف فایل‌های جانبی دیتابیس قدیمی
    await _deleteDatabaseSidecars(databaseFile);

    if (await backupFile.exists()) {
      throw StateError(
        'Backup already exists. Original database was not replaced.',
      );
    }

    // نگهداری نسخه اصلی
    await databaseFile.rename(backupFile.path);

    try {
      // جایگزینی دیتابیس قدیمی با نسخه رمزگذاری‌شده
      await tempFile.rename(databaseFile.path);
    } catch (_) {
      // اگر جایگزینی شکست خورد، نسخه اصلی را برگردان
      if (!await databaseFile.exists() && await backupFile.exists()) {
        await backupFile.rename(databaseFile.path);
      }

      rethrow;
    }

    // تأیید نهایی دیتابیس جایگزین‌شده
    _verifyEncrypted(databaseFile, key, checkIntegrity: true);
  }

  /// بازیابی در صورت توقف ناگهانی برنامه وسط مهاجرت
  static Future<void> _recoverInterruptedMigration({
    required File databaseFile,
    required File backupFile,
    required File tempFile,
    required String key,
  }) async {
    if (await databaseFile.exists()) {
      return;
    }

    if (!await backupFile.exists()) {
      if (await tempFile.exists()) {
        throw StateError(
          'Temporary encrypted database exists without original backup. '
          'Manual recovery required.',
        );
      }

      return;
    }

    // اگر فایل رمزگذاری‌شده کامل است، آن را نهایی کن.
    if (await tempFile.exists()) {
      try {
        _verifyEncrypted(tempFile, key, checkIntegrity: true);

        await tempFile.rename(databaseFile.path);

        return;
      } catch (_) {
        // نسخه موقت معتبر نیست؛ نسخه اصلی را بازیابی کن.
        await _deleteDatabaseFiles(tempFile);
      }
    }

    // بازگرداندن دیتابیس اصلی
    await backupFile.rename(databaseFile.path);
  }

  /// بررسی رمزگذاری و صحت دیتابیس

  static void _verifyEncrypted(
    File file,
    String key, {
    required bool checkIntegrity,
  }) {
    if (!file.existsSync() || file.lengthSync() == 0) {
      throw StateError('Encrypted database file does not exist or is empty!');
    }

    // تست اول: تلاش برای خواندن بدون کلید
    final noKeyDb = sqlite.sqlite3.open(file.path);
    var readableWithoutKey = false;

    try {
      try {
        noKeyDb.select('SELECT count(*) FROM sqlite_master;');
        readableWithoutKey = true;
      } catch (_) {
        readableWithoutKey = false;
      }
    } finally {
      noKeyDb.dispose();
    }

    if (readableWithoutKey) {
      throw StateError(
        'SECURITY FAILURE: Database is readable without encryption key!',
      );
    }

    // تست دوم: باز کردن با کلید واقعی
    final db = sqlite.sqlite3.open(file.path);

    try {
      final cipherVersion = db.select('PRAGMA cipher_version;');

      if (cipherVersion.isEmpty) {
        throw StateError('SQLCipher is unavailable!');
      }

      db.execute("PRAGMA key = '${_escape(key)}';");

      db.select('SELECT count(*) FROM sqlite_master;');

      if (checkIntegrity) {
        final results = db.select('PRAGMA integrity_check;');

        if (results.length != 1 ||
            results.first.values.first.toString() != 'ok') {
          throw StateError('Encrypted database integrity check failed!');
        }
      }
    } finally {
      db.dispose();
    }
  }

  /// حذف فایل دیتابیس و فایل‌های جانبی آن
  static Future<void> _deleteDatabaseFiles(File file) async {
    await _deleteDatabaseSidecars(file);

    if (await file.exists()) {
      await file.delete();
    }
  }

  /// حذف فایل‌های WAL و SHM و Journal
  static Future<void> _deleteDatabaseSidecars(File file) async {
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final sidecar = File('${file.path}$suffix');

      if (await sidecar.exists()) {
        await sidecar.delete();
      }
    }
  }
}
