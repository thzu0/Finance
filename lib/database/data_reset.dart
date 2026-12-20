import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import 'package:finance/database/app_database.dart';
import 'package:finance/database/database_provider.dart';
import 'package:finance/database/seed_categories.dart';
import 'package:finance/database/app_setting.dart';

import 'package:finance/security/service/secure_store.dart';

import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/background/background_task_dispatcher.dart'
    show taskCheckBudget;

const String _resetMarkerName = 'finance_data_reset.pending';

bool _resetInProgress = false;

/// مسیر نشانگر مستقل از دیتابیس و تنظیمات کاربر
Future<File> _getResetMarker() async {
  final dir = await getApplicationSupportDirectory();
  return File(p.join(dir.path, _resetMarkerName));
}

/// ثبت پایدار شروع عملیات پاک‌سازی
Future<File> _writeResetMarker() async {
  final marker = await _getResetMarker();

  await marker.parent.create(recursive: true);

  await marker.writeAsString('reset_v1', flush: true);

  debugPrint('[DataReset] Reset marker created.');
  return marker;
}

/// حذف نشانگر فقط پس از تکمیل تمام مراحل
Future<void> _removeResetMarker(File marker) async {
  if (await marker.exists()) {
    await marker.delete();
  }

  debugPrint('[DataReset] Reset marker removed.');
}

/// حذف فایل‌هایی که متعلق به خود برنامه هستند
Future<void> _deleteMatchingFiles(Directory directory, RegExp pattern) async {
  if (!await directory.exists()) return;

  final failures = <Object>[];

  await for (final entity in directory.list(followLinks: false)) {
    if (entity is! File) continue;

    final name = p.basename(entity.path);

    if (!pattern.hasMatch(name)) continue;

    try {
      await entity.delete();
      debugPrint('[DataReset] Deleted app file: $name');
    } catch (e) {
      failures.add(e);
      debugPrint('[DataReset] Failed to delete $name: $e');
    }
  }

  if (failures.isNotEmpty) {
    throw FileSystemException(
      'Could not delete ${failures.length} app-owned file(s)',
      directory.path,
    );
  }
}

/// پاک‌سازی عکس پروفایل و PDF گزارش‌ها
///
/// فایل دیتابیس و فایل‌های پشتیبان مهاجرت حذف نمی‌شوند.
Future<void> _cleanupUserFiles() async {
  final failures = <String>[];

  try {
    final documents = await getApplicationDocumentsDirectory();

    await _deleteMatchingFiles(documents, RegExp(r'^avatar_\d+\.jpg$'));
  } catch (e, stackTrace) {
    failures.add('profile images');
    debugPrint('[DataReset] Avatar cleanup failed: $e');
    debugPrintStack(stackTrace: stackTrace);
  }

  try {
    final temporary = await getTemporaryDirectory();

    await _deleteMatchingFiles(temporary, RegExp(r'^minty_report_\d+\.pdf$'));
  } catch (e, stackTrace) {
    failures.add('PDF reports');
    debugPrint('[DataReset] PDF cleanup failed: $e');
    debugPrintStack(stackTrace: stackTrace);
  }

  if (failures.isNotEmpty) {
    throw StateError(
      'Some user files could not be deleted: ${failures.join(', ')}',
    );
  }
}

/// انجام مراحل پاک‌سازی
///
/// این تابع قابل اجرای مجدد است و برای تست هم امکان تزریق
/// دیتابیس و عملیات ذخیره‌سازی مستقل را فراهم می‌کند.
Future<void> _performDataReset({
  AppDatabase? databaseOverride,
  Future<void> Function()? clearSettingsOverride,
  Future<void> Function()? clearSecureStorageOverride,
  Future<void> Function()? cleanupFilesOverride,
}) async {
  final db = databaseOverride ?? database;

  // ۱. پاک‌سازی دیتابیس در یک تراکنش
  await db.transaction(() async {
    await db.delete(db.transactions).go();
    await db.delete(db.budgets).go();
    await db.delete(db.unparsedSmsMessages).go();
    await db.delete(db.notifications).go();
    await db.delete(db.categories).go();
  });

  // ۲. ساخت مجدد دسته‌بندی‌های پیش‌فرض
  await seedCategoriesIfEmpty(databaseOverride: db);

  // ۳. پاک‌سازی تنظیمات برنامه
  final clearSettings = clearSettingsOverride ?? AppSettings.instance.clearAll;

  await clearSettings();

  // ۴. پاک‌سازی اطلاعات حساس
  // SecureStore.clearAll کلید db_key را حفظ می‌کند.
  final clearSecureStorage =
      clearSecureStorageOverride ?? SecureStore.instance.clearAll;

  await clearSecureStorage();

  // ۵. پاک‌سازی فایل‌های شخصی
  final cleanupFiles = cleanupFilesOverride ?? _cleanupUserFiles;

  await cleanupFiles();

  // ۶. اطلاع‌رسانی به صفحات
  transactionsTicker.value++;
  budgetsTicker.value++;
  unparsedSmsTicker.value++;
  notificationsTicker.value++;

  debugPrint('[DataReset] Data reset steps completed.');
}

/// پاک‌سازی اطلاعات شخصی کاربر
Future<void> clearAllData() async {
  if (_resetInProgress) {
    throw StateError('Another data reset is already running.');
  }

  _resetInProgress = true;

  try {
    // ابتدا تسک پس‌زمینه و اعلان‌ها لغو شوند.
    // تا قبل از موفقیت این مرحله، هیچ داده‌ای حذف نمی‌شود.
    await Workmanager().cancelByUniqueName(taskCheckBudget);

    await LocalPushService.instance.cancelAll();

    // ثبت نشانگر پیش از هر عملیات مخرب
    final marker = await _writeResetMarker();

    // اجرای پاک‌سازی
    await _performDataReset();

    // نشانگر فقط پس از موفقیت همه مراحل حذف می‌شود.
    await _removeResetMarker(marker);

    debugPrint('[DataReset] All user data cleared successfully.');
  } catch (e, stackTrace) {
    // نشانگر عمداً باقی می‌ماند تا اجرای بعدی بتواند
    // عملیات ناقص را دوباره تکمیل کند.
    debugPrint('[DataReset] Reset incomplete: $e');
    debugPrintStack(stackTrace: stackTrace);
    rethrow;
  } finally {
    _resetInProgress = false;
  }
}

/// بازیابی پاک‌سازی نیمه‌تمام هنگام راه‌اندازی برنامه.
///
/// باید پیش از CardService، همگام‌سازی SMS و نمایش صفحات اجرا شود.
/// true یعنی یک پاک‌سازی نیمه‌تمام بازیابی و تکمیل شده است.
Future<bool> recoverPendingDataReset() async {
  final marker = await _getResetMarker();

  if (!await marker.exists()) return false;

  if (_resetInProgress) {
    throw StateError('Another data reset is already running.');
  }

  _resetInProgress = true;

  try {
    debugPrint('[DataReset] Incomplete reset detected. Recovering...');

    await _performDataReset();

    await _removeResetMarker(marker);

    debugPrint('[DataReset] Pending reset recovered successfully.');

    return true;
  } catch (e, stackTrace) {
    // در صورت شکست، نشانگر حذف نمی‌شود.
    debugPrint('[DataReset] Recovery failed: $e');
    debugPrintStack(stackTrace: stackTrace);
    rethrow;
  } finally {
    _resetInProgress = false;
  }
}

/// فقط برای تست بازیابی با دیتابیس مستقل
@visibleForTesting
Future<bool> recoverPendingDataResetForTesting({
  required File marker,
  required AppDatabase testDatabase,
  required Future<void> Function() clearSettings,
  required Future<void> Function() clearSecureStorage,
  required Future<void> Function() cleanupFiles,
}) async {
  if (_resetInProgress) {
    throw StateError('Another data reset is already running.');
  }

  _resetInProgress = true;

  try {
    if (!await marker.exists()) return false;

    await _performDataReset(
      databaseOverride: testDatabase,
      clearSettingsOverride: clearSettings,
      clearSecureStorageOverride: clearSecureStorage,
      cleanupFilesOverride: cleanupFiles,
    );

    await _removeResetMarker(marker);

    return true;
  } catch (e, stackTrace) {
    debugPrint('[DataReset] Test recovery failed: $e');
    debugPrintStack(stackTrace: stackTrace);
    rethrow;
  } finally {
    _resetInProgress = false;
  }
}
