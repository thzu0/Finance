import 'package:finance/database/app_database.dart';
import 'package:finance/database/app_setting.dart';
import 'package:finance/database/budget_repository.dart';

import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/notification/notification_service.dart';

import 'package:finance/utils/farsi_number_extensions.dart';

import 'package:flutter/foundation.dart';
import 'package:persian_datetime_picker/persian_datetime_picker.dart';

class BudgetAlertService {
  BudgetAlertService._();

  static const _kEnabled = 'notif_enabled';
  static const _kBudgetAlert = 'notif_budget_alert';

  static const _warnLevel = 80;
  static const _overLevel = 100;

  // جلوگیری از اجرای هم‌زمان در همین Isolate.
  // جلوگیری بین Isolateها توسط Unique Index دیتابیس انجام می‌شود.
  static final Set<String> _inFlight = {};

  static Future<void> check({required int categoryId}) async {
    await _check(categoryId: categoryId);
  }

  static Future<void> checkAll() async {
    await _check();
  }

  static Future<void> _check({int? categoryId}) async {
    try {
      final settings = AppSettings.instance;

      if (!settings.get<bool>(_kEnabled, true) ||
          !settings.get<bool>(_kBudgetAlert, true)) {
        return;
      }

      final now = DateTime.now();
      final jalali = Jalali.fromDateTime(now);

      final rows = await getBudgetsForMonth(jalali.year, jalali.month);

      final activeRows = rows
          .where((row) => isBudgetActiveOnDate(row.budget, now))
          .toList();

      // هشدار بودجه هر دسته
      for (final row in activeRows) {
        if (categoryId != null && row.budget.categoryId != categoryId) {
          continue;
        }

        if (row.budget.amount <= 0) continue;

        final percent = (row.spent * 100 / row.budget.amount).floor();

        final periodIdentity = _periodIdentity(row.budget);

        await _alertForLevel(
          idKey: '${row.budget.id}:$periodIdentity',
          pushId: 1000 + row.budget.id * 2,
          label: 'بودجه‌ی ${row.category.name}',
          percent: percent,
        );
      }

      // هشدار بودجه کل
      if (activeRows.length >= 2) {
        final totalLimit = activeRows.fold<double>(
          0,
          (sum, row) => sum + row.budget.amount,
        );

        final totalSpent = activeRows.fold<double>(
          0,
          (sum, row) => sum + row.spent,
        );

        if (totalLimit > 0) {
          final percent = (totalSpent * 100 / totalLimit).floor();

          final identities =
              activeRows
                  .map(
                    (row) => '${row.budget.id}:${_periodIdentity(row.budget)}',
                  )
                  .toList()
                ..sort();

          await _alertForLevel(
            idKey: 'total:${identities.join(',')}',
            pushId: 900,
            label: 'بودجه‌ی کل',
            percent: percent,
          );
        }
      }
    } catch (e, stackTrace) {
      debugPrint('BudgetAlertService.check failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  static String _periodIdentity(Budget budget) {
    if (budget.period == 'monthly' || budget.period == 'month') {
      final j = Jalali.fromDateTime(budget.startDate);

      return 'monthly-${j.year}-${j.month}';
    }

    final start = DateTime(
      budget.startDate.year,
      budget.startDate.month,
      budget.startDate.day,
    );

    final rawEnd = budget.endDate ?? budget.startDate;

    final end = DateTime(rawEnd.year, rawEnd.month, rawEnd.day);

    return 'custom-${start.millisecondsSinceEpoch}'
        '-${end.millisecondsSinceEpoch}';
  }

  static Future<void> _alertForLevel({
    required String idKey,
    required int pushId,
    required String label,
    required int percent,
  }) async {
    if (percent >= _overLevel) {
      await _notifyOnce(
        idKey: idKey,
        pushId: pushId + 1,
        label: label,
        level: _overLevel,
        percent: percent,
      );
    } else if (percent >= _warnLevel) {
      await _notifyOnce(
        idKey: idKey,
        pushId: pushId,
        label: label,
        level: _warnLevel,
        percent: percent,
      );
    }
  }

  static Future<void> _notifyOnce({
    required String idKey,
    required int pushId,
    required String label,
    required int level,
    required int percent,
  }) async {
    final key = 'budget:$idKey:$level';

    if (!_inFlight.add(key)) return;

    try {
      final over = level >= _overLevel;
      final p = percent.toString().farsiNumber;

      final title = over ? 'از سقف بودجه رد شدی' : 'نزدیک سقف بودجه‌ای';

      final body = over
          ? '$label رو رد کردی (٪$p مصرف)'
          : '٪$p از $label رو مصرف کردی';

      // رزرو رویداد در دیتابیس.
      // legacyPayload برای شناسایی تاریخچه نسخه‌های قبلی است.
      final reservationId = await NotificationService.reserveForDelivery(
        title: title,
        body: body,
        type: 'budget',
        dedupeKey: key,
        payload: key,
        legacyPayload: key,
      );

      // رویداد قبلاً ثبت یا رزرو شده است.
      if (reservationId == null) return;

      try {
        await LocalPushService.instance.showNow(
          id: pushId,
          title: title,
          body: body,
          payload: LocalPushService.payloadBudget,
        );

        await NotificationService.setDeliveryStatus(
          id: reservationId,
          status: 'sent',
        );
      } catch (e) {
        await NotificationService.setDeliveryStatus(
          id: reservationId,
          status: 'failed',
        );

        rethrow;
      }
    } finally {
      _inFlight.remove(key);
    }
  }
}
