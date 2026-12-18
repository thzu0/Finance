import 'package:finance/database/app_database.dart';

import 'package:finance/database/app_setting.dart';
import 'package:finance/database/budget_repository.dart';
import 'package:finance/database/database_provider.dart';

import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/notification/notification_service.dart';

import 'package:finance/utils/farsi_number_extensions.dart';

import 'package:flutter/foundation.dart';
import 'package:persian_datetime_picker/persian_datetime_picker.dart';

class BudgetAlertService {
  BudgetAlertService._();

  static const _kEnabled = 'notif_enabled';
  static const _kBudgetAlert = 'notif_budget_alert';
  static const _kSent = 'budget_alerts_sent';

  static const _warnLevel = 80;
  static const _overLevel = 100;

  // جلوگیری از اجرای هم‌زمان یک هشدار در همین Isolate.
  static final Set<String> _inFlight = {};

  /// بررسی بودجه مربوط به یک دسته بعد از ثبت هزینه.
  static Future<void> check({required int categoryId}) async {
    await _check(categoryId: categoryId);
  }

  /// بررسی تمام بودجه‌های فعال؛ مخصوص Background Worker.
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

      // بودجه‌های فعال در همین لحظه.
      final activeRows = rows
          .where((row) => isBudgetActiveOnDate(row.budget, now))
          .toList();

      // هشدار بودجه هر دسته.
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

      // هشدار بودجه کل.
      // حتی در check(categoryId)، مجموع تمام بودجه‌های فعال بررسی می‌شود.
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

  /// شناسه دوره برای جلوگیری از تکرار هشدار.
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
    // کلید یکتا برای بودجه، دوره و سطح هشدار.
    final key = 'budget:$idKey:$level';

    if (!_inFlight.add(key)) return;

    try {
      final settings = AppSettings.instance;

      final sent = settings
          .get<List<dynamic>>(_kSent, [])
          .map((value) => value.toString())
          .toList();

      if (sent.contains(key)) return;

      // اگر سابقه اعلان قبلاً ایجاد شده باشد، دوباره درج نمی‌کنیم.
      final existing =
          await (database.select(database.notifications)
                ..where((n) => n.payload.equals(key))
                ..limit(1))
              .get();

      final over = level >= _overLevel;
      final p = percent.toString().farsiNumber;

      final title = over ? 'از سقف بودجه رد شدی' : 'نزدیک سقف بودجه‌ای';

      final body = over
          ? '$label رو رد کردی (٪$p مصرف)'
          : '٪$p از $label رو مصرف کردی';

      // تاریخچه فقط در صورت نبود سابقه ایجاد می‌شود.
      if (existing.isEmpty) {
        await NotificationService.create(
          title: title,
          body: body,
          type: 'budget',
          payload: key,
        );
      }

      // payload عمومی برای هدایت کلیک به تب بودجه.
      await LocalPushService.instance.showNow(
        id: pushId,
        title: title,
        body: body,
        payload: LocalPushService.payloadBudget,
      );

      // فقط بعد از موفقیت نمایش اعلان، کلید ارسال‌شده ذخیره می‌شود.
      if (!sent.contains(key)) {
        sent.add(key);

        // فهرست را محدود نگه می‌داریم.
        if (sent.length > 500) {
          sent.removeRange(0, sent.length - 500);
        }

        await settings.set(_kSent, sent);
      }
    } finally {
      _inFlight.remove(key);
    }
  }
}
