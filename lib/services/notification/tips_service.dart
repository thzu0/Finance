import 'package:finance/database/app_setting.dart';
import 'package:finance/database/transaction_repository.dart';
import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/notification/notification_service.dart';
import 'package:finance/utils/farsi_number_extensions.dart';

import 'package:flutter/foundation.dart';

class SmartSuggestionService {
  SmartSuggestionService._();

  static final SmartSuggestionService instance = SmartSuggestionService._();

  static const _kEnabled = 'notif_enabled';
  static const _kTips = 'notif_tips';
  static const _kLastSent = 'tips_last_sent_ms';

  static String _money(double amount) {
    if (amount <= 0) return '۰ تومان';

    if (amount >= 1000000) {
      final m = (amount / 1000000).toStringAsFixed(1);
      return '${m.farsiNumber} میلیون تومان';
    }

    if (amount >= 1000) {
      final k = (amount / 1000).toStringAsFixed(0);
      return '${k.farsiNumber} هزار تومان';
    }

    return '${amount.toStringAsFixed(0).farsiNumber} تومان';
  }

  static Future<({String title, String body})?> _build() async {
    final now = DateTime.now();
    final s = await getMonthSummary(now);

    if (s.expense == 0 && s.prevExpense == 0) return null;

    if (s.prevExpense == 0) {
      final top = await _topCategory(now);

      if (top != null) {
        return (
          title: 'بیشترین خرج این ماه',
          body: 'بیشترین خرجت تو دسته‌ی «$top» بوده',
        );
      }

      return (
        title: 'یه نگاه به خرج‌هات',
        body: 'این ماه ${_money(s.expense)} خرج کردی',
      );
    }

    final change = ((s.expense - s.prevExpense) / s.prevExpense) * 100;

    if (change <= -5) {
      final pct = change.abs().toStringAsFixed(0).farsiNumber;

      return (
        title: 'آفرین 👏',
        body: 'این ماه $pct٪ کمتر از ماه قبل خرج کردی',
      );
    }

    if (change >= 10) {
      final pct = change.abs().toStringAsFixed(0).farsiNumber;
      final top = await _topCategory(now);
      final extra = top != null ? '، بیشترش تو «$top»' : '';

      return (
        title: 'یه هشدار دوستانه',
        body: 'این ماه $pct٪ بیشتر از ماه قبل خرج کردی$extra',
      );
    }

    return null;
  }

  static Future<String?> _topCategory(DateTime ref) async {
    final list = await getExpenseByCategory(ref);

    if (list.isEmpty) return null;

    return list.first.label;
  }

  /// شروع هفته جاری برای ساخت شناسه پایدار رویداد
  static DateTime _weekStart(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  static String _eventKey(DateTime now, {required bool force}) {
    final week = _weekStart(now);

    final dateKey =
        '${week.year}-${week.month.toString().padLeft(2, '0')}'
        '-${week.day.toString().padLeft(2, '0')}';

    return force ? 'tips:force:$dateKey' : 'tips:regular:$dateKey';
  }

  /// ارسال فوری پیشنهاد
  static Future<void> sendNow({bool force = false}) async {
    try {
      final settings = AppSettings.instance;

      if (!settings.get<bool>(_kEnabled, true)) return;
      if (!settings.get<bool>(_kTips, false)) return;

      final now = DateTime.now();

      final suggestion = await _build();
      if (suggestion == null) return;

      // محدودیت ۷ روزه برای ارسال عادی
      if (!force) {
        final last = settings.get<int>(_kLastSent, 0);
        final diff = now.millisecondsSinceEpoch - last;

        if (diff < const Duration(days: 7).inMilliseconds) {
          return;
        }
      }

      final key = _eventKey(now, force: force);

      // رزرو اتمیک رویداد در دیتابیس
      final reservationId = await NotificationService.reserveForDelivery(
        title: suggestion.title,
        body: suggestion.body,
        type: 'tips',
        dedupeKey: key,
      );

      // قبلاً ارسال یا توسط Worker دیگری رزرو شده است
      if (reservationId == null) return;

      // ارسال اعلان
      try {
        await LocalPushService.instance.showNow(
          id: LocalPushService.idTips,
          title: suggestion.title,
          body: suggestion.body,
          payload: LocalPushService.payloadTips,
        );
      } catch (e) {
        await NotificationService.setDeliveryStatus(
          id: reservationId,
          status: 'failed',
        );

        rethrow;
      }

      // ثبت موفقیت ارسال
      await NotificationService.setDeliveryStatus(
        id: reservationId,
        status: 'sent',
      );

      // بروزرسانی زمان آخرین ارسال
      try {
        await settings.set(_kLastSent, DateTime.now().millisecondsSinceEpoch);
      } catch (e) {
        debugPrint('Failed to update tips last sent time: $e');
      }
    } catch (e, stackTrace) {
      debugPrint('SmartSuggestionService.sendNow failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
}
