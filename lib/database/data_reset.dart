import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import 'package:finance/database/database_provider.dart';
import 'package:finance/database/seed_categories.dart';
import 'package:finance/database/app_setting.dart';

import 'package:finance/security/service/secure_store.dart';

import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/background/background_task_dispatcher.dart'
    show taskCheckBudget;

/// فقط فایل‌هایی را حذف می‌کند که با الگوی متعلق به خود برنامه مطابقت دارند.
///
/// فایل‌ها و پوشه‌های دیگر دست‌نخورده باقی می‌مانند.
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

/// پاک‌سازی عکس‌های پروفایل و PDFهای گزارش.
///
/// فایل‌های مهاجرت دیتابیس عمداً در این تابع بررسی یا حذف نمی‌شوند.
Future<void> _cleanupUserFiles() async {
  final failures = <String>[];

  // عکس‌های پروفایل
  try {
    final documents = await getApplicationDocumentsDirectory();

    await _deleteMatchingFiles(documents, RegExp(r'^avatar_\d+\.jpg$'));
  } catch (e, stackTrace) {
    failures.add('profile images');
    debugPrint('[DataReset] Avatar cleanup failed: $e');
    debugPrintStack(stackTrace: stackTrace);
  }

  // PDFهای صادرشده توسط برنامه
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
      'User data was cleared, but some files could not be deleted: '
      '${failures.join(', ')}. Run the reset again to retry cleanup.',
    );
  }
}

/// پاک‌سازی اطلاعات شخصی کاربر
///
/// کلید رمزگذاری دیتابیس حفظ می‌شود، چون دیتابیس همچنان
/// فعال است و دسته‌بندی‌های پیش‌فرض دوباره ساخته می‌شوند.
Future<void> clearAllData() async {
  // ۱. لغو تسک پس‌زمینه بودجه و اعلان‌های زمان‌بندی‌شده
  //
  // اگر لغو ناموفق باشد، پاک‌سازی اطلاعات شروع نمی‌شود.
  try {
    await Workmanager().cancelByUniqueName(taskCheckBudget);

    await LocalPushService.instance.cancelAll();
  } catch (e, stackTrace) {
    debugPrint('[DataReset] Failed to cancel scheduled tasks: $e');
    debugPrintStack(stackTrace: stackTrace);
    rethrow;
  }

  // ۲. پاک‌سازی جداول دیتابیس در یک تراکنش
  await database.transaction(() async {
    await database.delete(database.transactions).go();

    await database.delete(database.budgets).go();

    await database.delete(database.unparsedSmsMessages).go();

    await database.delete(database.notifications).go();

    await database.delete(database.categories).go();
  });

  // ۳. ساخت مجدد دسته‌بندی‌های پیش‌فرض
  await seedCategoriesIfEmpty();

  // ۴. پاک کردن تنظیمات قدیمی
  // شامل مسیر عکس پروفایل و اطلاعات SMS
  await AppSettings.instance.clearAll();

  // ۵. پاک کردن اطلاعات حساس از Secure Storage
  // کلید db_key عمداً حفظ می‌شود.
  await SecureStore.instance.clearAll();

  // ۶. اطلاع‌رسانی به صفحات برای تازه‌سازی اطلاعات
  transactionsTicker.value++;
  budgetsTicker.value++;
  unparsedSmsTicker.value++;
  notificationsTicker.value++;

  // ۷. حذف فایل‌های متعلق به برنامه
  // فایل‌های مهاجرت دیتابیس در این مرحله حذف نمی‌شوند.
  await _cleanupUserFiles();

  debugPrint('[DataReset] All user data has been cleared successfully.');
}
