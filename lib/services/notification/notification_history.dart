import 'dart:async';
import 'dart:ui';

import 'package:drift/drift.dart'
    show BooleanExpressionOperators, OrderingTerm, Value, ComparableExpr;
import 'package:finance/database/app_database.dart';
import 'package:finance/database/database_provider.dart';
import 'package:finance/security/service/secure_store.dart';
import 'package:finance/services/notification/notification_service.dart';
import 'package:finance/widget/tab_notifier.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class LocalPushService {
  LocalPushService._();

  static final LocalPushService instance = LocalPushService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  Future<void>? _initializationFuture;

  static const String _channelId = 'finance_app_channel';
  static const String _channelName = 'اعلان‌های مالی';
  static const String _channelDesc = 'یادآورها، هشدار بودجه و گزارش‌ها';

  static const int idDailyReminder = 100;
  static const int idWeeklyReport = 101;
  static const int idMonthlyReport = 102;
  static const int idBudgetAlert = 103;
  static const int idTips = 104;

  static const String payloadDaily = 'daily_reminder';
  static const String payloadWeekly = 'weekly_report';
  static const String payloadMonthly = 'monthly_report';
  static const String payloadBudget = 'budget_alert';
  static const String payloadTips = 'tips';

  /// راه‌اندازی سرویس بدون درخواست مجوز.
  /// این متد در Background Worker نیز قابل استفاده است.
  Future<void> init() {
    if (_initialized) {
      return Future<void>.value();
    }

    return _initializationFuture ??= _initialize().whenComplete(() {
      _initializationFuture = null;
    });
  }

  Future<void> _initialize() async {
    tz.initializeTimeZones();

    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
    } catch (_) {
      tz.setLocalLocation(tz.getLocation('Asia/Tehran'));
    }

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );

    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _plugin.initialize(
      settings: const InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      ),
      onDidReceiveNotificationResponse: _onTap,
      onDidReceiveBackgroundNotificationResponse: _onBackgroundTap,
    );

    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDesc,
        importance: Importance.high,
      ),
    );

    _initialized = true;
  }

  /// درخواست مجوز؛ فقط از اجرای اصلی برنامه فراخوانی شود.
  Future<void> requestPermissions() async {
    await init();

    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

    await androidPlugin?.requestNotificationsPermission();

    final iosPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();

    await iosPlugin?.requestPermissions(alert: true, badge: true, sound: true);
  }

  /// بررسی اینکه آیا برنامه با کلیک روی اعلان باز شده است.
  /// این متد را فقط از main و در Isolate اصلی اجرا کن.
  Future<void> handleInitialNotification() async {
    await init();

    final details = await _plugin.getNotificationAppLaunchDetails();

    if (details?.didNotificationLaunchApp != true) {
      return;
    }

    final response = details?.notificationResponse;
    if (response == null) return;

    final payload = response.payload;

    if (payload != null && payload.isNotEmpty) {
      openTabForNotification(payload);
    }

    await _recordTap(response);
  }

  // نمایش فوری
  Future<void> showNow({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {
    await init();

    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: _details(),
      payload: payload,
    );
  }

  // زمان‌بندی روزانه
  Future<void> scheduleDaily({
    required int id,
    required String title,
    required String body,
    required String payload,
    required int hour,
    required int minute,
  }) async {
    await init();
    await _cancel(id);

    final now = tz.TZDateTime.now(tz.local);

    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );

    if (scheduled.isBefore(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduled,
      notificationDetails: _details(),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: payload,
    );
  }

  // زمان‌بندی هفتگی
  Future<void> scheduleWeekly({
    required int id,
    required String title,
    required String body,
    required String payload,
    required int dayOfWeek,
    required int hour,
    required int minute,
  }) async {
    await init();
    await _cancel(id);

    final now = tz.TZDateTime.now(tz.local);

    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );

    while (scheduled.weekday != dayOfWeek || scheduled.isBefore(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }

    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduled,
      notificationDetails: _details(),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
      payload: payload,
    );
  }

  // زمان‌بندی ماهانه
  Future<void> scheduleMonthly({
    required int id,
    required String title,
    required String body,
    required String payload,
    required int dayOfMonth,
    required int hour,
    required int minute,
  }) async {
    await init();
    await _cancel(id);

    final now = tz.TZDateTime.now(tz.local);

    var scheduled = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      dayOfMonth,
      hour,
      minute,
    );

    if (scheduled.isBefore(now)) {
      scheduled = tz.TZDateTime(
        tz.local,
        now.year,
        now.month + 1,
        dayOfMonth,
        hour,
        minute,
      );
    }

    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduled,
      notificationDetails: _details(),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.dayOfMonthAndTime,
      payload: payload,
    );
  }

  // لغو
  Future<void> cancel(int id) async {
    await init();
    await _cancel(id);
  }

  Future<void> cancelAll() async {
    await init();
    await _plugin.cancelAll();
  }

  Future<void> _cancel(int id) => _plugin.cancel(id: id);

  // جزئیات نمایش
  NotificationDetails _details() {
    return const NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.high,
        priority: Priority.high,
        icon: '@mipmap/ic_launcher',
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
  }

  // کلیک اعلان وقتی برنامه در حال اجرا یا پس‌زمینه است.
  static void _onTap(NotificationResponse response) {
    final payload = response.payload;

    if (payload != null && payload.isNotEmpty) {
      openTabForNotification(payload);
    }

    unawaited(_recordTap(response));
  }

  // callback مربوط به عملیات پس‌زمینه؛ اینجا نباید تب UI را تغییر دهیم.
  @pragma('vm:entry-point')
  static void _onBackgroundTap(NotificationResponse response) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();

    try {
      await SecureStore.instance.load();

      debugPrint('Background notification action: ${response.payload}');

      await _recordTap(response);
    } catch (e, stackTrace) {
      debugPrint('Background notification tap failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  /// اطلاعات هر payload: (title, body, type)
  static (String, String, String)? _payloadInfo(String? payload) {
    if (payload == null || payload.isEmpty) return null;

    final parts = payload.split('|');

    if (parts.length == 3) {
      final key = parts[0];
      final title = parts[1];
      final body = parts[2];

      final type = _typeForPayload(key);
      if (type == null) return null;

      return (title, body, type);
    }

    final type = _typeForPayload(payload);
    if (type == null) return null;

    return _defaultTextFor(type);
  }

  static String? _typeForPayload(String? key) {
    switch (key) {
      case payloadDaily:
        return 'daily';
      case payloadWeekly:
        return 'weekly';
      case payloadMonthly:
        return 'monthly';
      case payloadBudget:
        return 'budget';
      case payloadTips:
        return 'tips';
      default:
        return null;
    }
  }

  static (String, String, String) _defaultTextFor(String type) {
    switch (type) {
      case 'daily':
        return (
          'یادآوری ثبت تراکنش‌ها',
          'امروز چه خرج‌هایی داشتی؟ بیا ثبتشون کن',
          'daily',
        );

      case 'weekly':
        return ('گزارش هفتگی', 'این هفته چقدر خرج کردی؟ ببین', 'weekly');

      case 'monthly':
        return (
          'خلاصه‌ی ماهانه',
          'مرور خرج و درآمد ماه گذشته‌ت آماده‌ست',
          'monthly',
        );

      case 'budget':
        return ('هشدار بودجه', 'به سقف بودجه‌ت رسیدی', 'budget');

      case 'tips':
        return ('پیشنهاد هوشمند', 'یه نکته برای کم کردن خرج', 'tips');

      default:
        return ('اعلان', '', 'daily');
    }
  }

  /// ثبت اعلان در تاریخچه با جلوگیری از تکراری شدن

  static String _dateKey(DateTime date) {
    return '${date.year}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  static ({String key, DateTime start, DateTime end}) _tapOccurrence(
    String type,
    DateTime now,
  ) {
    switch (type) {
      case 'daily':
        final start = DateTime(now.year, now.month, now.day);
        return (
          key: 'tap:daily:${_dateKey(start)}',
          start: start,
          end: start.add(const Duration(days: 1)),
        );

      case 'weekly':
        final today = DateTime(now.year, now.month, now.day);
        final start = today.subtract(Duration(days: today.weekday - 1));

        return (
          key: 'tap:weekly:${_dateKey(start)}',
          start: start,
          end: start.add(const Duration(days: 7)),
        );

      case 'monthly':
        final start = DateTime(now.year, now.month, 1);

        return (
          key:
              'tap:monthly:${now.year}-${now.month.toString().padLeft(2, '0')}',
          start: start,
          end: DateTime(now.year, now.month + 1, 1),
        );

      default:
        throw StateError('Unsupported notification type: $type');
    }
  }

  /// ثبت کلیک بدون ایجاد رکورد تکراری
  static Future<void> _recordTap(NotificationResponse response) async {
    final info = _payloadInfo(response.payload);
    if (info == null) return;

    final (title, body, type) = info;

    // بودجه و پیشنهاد هوشمند قبلاً هنگام ارسال
    // در NotificationService ثبت شده‌اند.
    if (type == 'budget' || type == 'tips') return;

    try {
      final occurrence = _tapOccurrence(type, DateTime.now());

      // اگر رویداد قبلاً با کلید جدید ثبت شده باشد،
      // فقط وضعیت آن را در صورت نیاز sent می‌کنیم.
      final existing =
          await (database.select(database.notifications)
                ..where((n) => n.dedupeKey.equals(occurrence.key))
                ..limit(1))
              .get();

      if (existing.isNotEmpty) {
        if (existing.first.deliveryStatus != 'sent') {
          await NotificationService.setDeliveryStatus(
            id: existing.first.id,
            status: 'sent',
          );
        }
        return;
      }

      // سازگاری با رکوردهای قدیمی که هنوز dedupeKey ندارند.
      final legacy =
          await (database.select(database.notifications)
                ..where(
                  (n) =>
                      n.type.equals(type) &
                      n.dedupeKey.isNull() &
                      n.createdAt.isBiggerOrEqualValue(occurrence.start) &
                      n.createdAt.isSmallerThanValue(occurrence.end),
                )
                ..orderBy([(n) => OrderingTerm.desc(n.createdAt)])
                ..limit(1))
              .get();

      if (legacy.isNotEmpty) {
        final changed =
            await (database.update(database.notifications)..where(
                  (n) => n.id.equals(legacy.first.id) & n.dedupeKey.isNull(),
                ))
                .write(
                  NotificationsCompanion(
                    dedupeKey: Value(occurrence.key),
                    deliveryStatus: const Value('sent'),
                  ),
                );

        if (changed > 0) {
          notificationsTicker.value++;
        }

        return;
      }

      // رزرو اتمیک برای اعلان‌هایی که تاریخچه ندارند.
      final id = await NotificationService.reserveForDelivery(
        title: title,
        body: body,
        type: type,
        dedupeKey: occurrence.key,
        payload: response.payload,
      );

      if (id != null) {
        await NotificationService.setDeliveryStatus(id: id, status: 'sent');
      } else {
        // ممکن است مسیر دیگری هم‌زمان همین رویداد را ثبت کرده باشد.
        final concurrent =
            await (database.select(database.notifications)
                  ..where((n) => n.dedupeKey.equals(occurrence.key))
                  ..limit(1))
                .get();

        if (concurrent.isNotEmpty &&
            concurrent.first.deliveryStatus != 'sent') {
          await NotificationService.setDeliveryStatus(
            id: concurrent.first.id,
            status: 'sent',
          );
        }
      }
    } catch (e, stackTrace) {
      debugPrint('Failed to record notification tap: $e');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
}
