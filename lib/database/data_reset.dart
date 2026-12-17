import 'package:flutter/foundation.dart';

import 'package:finance/database/database_provider.dart';
import 'package:finance/database/seed_categories.dart';
import 'package:finance/database/app_setting.dart';

import 'package:finance/security/service/secure_store.dart';

import 'package:finance/services/notification/notification_history.dart';

/// پاک‌سازی اطلاعات شخصی کاربر
///
/// کلید رمزگذاری دیتابیس حفظ می‌شود، چون دیتابیس همچنان
/// فعال است و دسته‌بندی‌های پیش‌فرض دوباره ساخته می‌شوند.
Future<void> clearAllData() async {
  // ۱. لغو اعلان‌های زمان‌بندی‌شده و در انتظار
  try {
    await LocalPushService.instance.cancelAll();
  } catch (e) {
    debugPrint('Failed to cancel notifications: $e');
  }

  // ۲. پاک‌سازی جداول دیتابیس در یک تراکنش
  await database.transaction(() async {
    // ابتدا اطلاعات وابسته
    await database.delete(database.transactions).go();

    await database.delete(database.budgets).go();

    await database.delete(database.unparsedSmsMessages).go();

    // پاک کردن تاریخچه اعلان‌ها
    await database.delete(database.notifications).go();

    // در نهایت دسته‌بندی‌ها
    await database.delete(database.categories).go();
  });

  // ۳. ساخت مجدد دسته‌بندی‌های پیش‌فرض
  await seedCategoriesIfEmpty();

  // ۴. پاک کردن تنظیمات قدیمی
  // شامل اطلاعات SMS و کلیدهای قدیمی کارت
  await AppSettings.instance.clearAll();

  // ۵. پاک کردن اطلاعات حساس از Secure Storage
  // کلید db_key عمداً حفظ می‌شود.
  await SecureStore.instance.clearAll();

  // ۶. اطلاع‌رسانی به صفحات برای تازه‌سازی اطلاعات
  transactionsTicker.value++;
  budgetsTicker.value++;
  unparsedSmsTicker.value++;
  notificationsTicker.value++;

  debugPrint('All user data has been cleared successfully.');
}
