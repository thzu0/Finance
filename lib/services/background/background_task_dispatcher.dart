import 'dart:ui';

import 'package:finance/database/app_setting.dart';
import 'package:finance/security/service/secure_store.dart';
import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/notification/notification_scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

const String taskCheckBudget = 'check_budget';
const String taskDailyReminder = 'daily_reminder';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();

    debugPrint('[FinanceWorker] Started: $task');

    try {
      await SecureStore.instance.load();
      await AppSettings.instance.load();
      await LocalPushService.instance.init();

      switch (task) {
        case taskCheckBudget:
          debugPrint('[FinanceWorker] Budget check started');

          await NotificationScheduler.instance.checkBudgetAlert();

          debugPrint('[FinanceWorker] Budget check completed');
          break;

        case taskDailyReminder:
          await NotificationScheduler.instance.fireDailyReminder();
          break;

        default:
          debugPrint('[FinanceWorker] Unknown task: $task');
          return false;
      }

      debugPrint('[FinanceWorker] Finished successfully: $task');
      return true;
    } catch (e, stackTrace) {
      debugPrint('[FinanceWorker] Failed: $e');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  });
}
