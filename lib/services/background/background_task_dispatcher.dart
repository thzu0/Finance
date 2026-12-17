import 'dart:ui';

import 'package:finance/database/app_setting.dart';
import 'package:finance/security/service/secure_store.dart';
import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/notification/notification_scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

/// نام تسک‌های پس‌زمینه
const String taskCheckBudget = 'check_budget';
const String taskDailyReminder = 'daily_reminder';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();

    // آماده‌سازی پلاگین‌ها در ایزوله‌ی پس‌زمینه
    DartPluginRegistrant.ensureInitialized();

    try {
      // ابتدا کلید دیتابیس و اطلاعات امن
      await SecureStore.instance.load();

      // سپس تنظیمات برنامه
      await AppSettings.instance.load();

      // راه‌اندازی سرویس اعلان
      await LocalPushService.instance.init();

      switch (task) {
        case taskCheckBudget:
          await NotificationScheduler.instance.checkBudgetAlert();
          break;

        case taskDailyReminder:
          await NotificationScheduler.instance.fireDailyReminder();
          break;
      }

      return true;
    } catch (e, stackTrace) {
      debugPrint('Background task failed: $e');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  });
}
