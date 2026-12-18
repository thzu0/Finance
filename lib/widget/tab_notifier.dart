import 'package:flutter/foundation.dart';

/// اندیس تب فعال در RootPage
/// 0 خانه، 1 تراکنش‌ها، 2 بودجه، 3 تحلیل، 4 پروفایل
final ValueNotifier<int> activeTab = ValueNotifier<int>(0);

/// تغییر تب فعال از هر قسمت برنامه
void selectAppTab(int index) {
  if (index < 0 || index > 4) return;

  activeTab.value = index;
}

/// تعیین مقصد اعلان بر اساس payload
int getTabForNotification(String? payload) {
  final key = payload?.split('|').first;

  switch (key) {
    case 'daily_reminder':
      return 1;

    case 'budget_alert':
      return 2;

    case 'weekly_report':
    case 'monthly_report':
    case 'tips':
      return 3;

    default:
      return 0;
  }
}

/// باز کردن تب مرتبط با اعلان
void openTabForNotification(String? payload) {
  selectAppTab(getTabForNotification(payload));
}
