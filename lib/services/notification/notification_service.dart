import 'package:drift/drift.dart';
import 'package:finance/database/app_database.dart';
import 'package:finance/database/database_provider.dart';

class NotificationService {
  NotificationService._();

  /// ساخت اعلان معمولی
  static Future<int> create({
    required String title,
    required String body,
    required String type,
    String? payload,
  }) async {
    final id = await database
        .into(database.notifications)
        .insert(
          NotificationsCompanion.insert(
            title: title,
            body: body,
            type: type,
            payload: Value(payload),
            createdAt: DateTime.now(),
          ),
        );

    notificationsTicker.value++;
    return id;
  }

  /// رزرو اتمیک یک رویداد برای ارسال.
  ///
  /// ایندکس Unique دیتابیس مانع رزرو هم‌زمان یک رویداد
  /// توسط چند Worker می‌شود.
  ///
  /// اگر رویداد قبلاً sent شده باشد، null برمی‌گرداند.
  /// اگر pending تازه باشد، Worker دیگر اجازه ارسال ندارد.
  /// اگر failed یا pending قدیمی باشد، امکان تلاش مجدد دارد.

  static Future<int?> reserveForDelivery({
    required String title,
    required String body,
    required String type,
    required String dedupeKey,
    String? payload,
    String? legacyPayload,
    Duration stalePendingAfter = const Duration(minutes: 5),
  }) async {
    final now = DateTime.now();
    final staleBefore = now.subtract(stalePendingAfter);

    final id = await database.transaction(() async {
      Future<int?> claimExisting(AppNotification existing) async {
        if (existing.deliveryStatus == 'sent') return null;

        final changed =
            await (database.update(database.notifications)..where(
                  (n) =>
                      n.id.equals(existing.id) &
                      (n.deliveryStatus.equals('failed') |
                          (n.deliveryStatus.equals('pending') &
                              n.createdAt.isSmallerOrEqualValue(staleBefore))),
                ))
                .write(
                  NotificationsCompanion(
                    title: Value(title),
                    body: Value(body),
                    payload: Value(payload),
                    deliveryStatus: const Value('pending'),
                    createdAt: Value(now),
                  ),
                );

        return changed == 1 ? existing.id : null;
      }

      // ۱. بررسی رویدادی که قبلاً کلید یکتا گرفته است.
      final existingRows =
          await (database.select(database.notifications)
                ..where((n) => n.dedupeKey.equals(dedupeKey))
                ..limit(1))
              .get();

      if (existingRows.isNotEmpty) {
        return claimExisting(existingRows.first);
      }

      // ۲. پیدا کردن تاریخچه قدیمی بدون dedupeKey.
      if (legacyPayload != null) {
        final legacyRows =
            await (database.select(database.notifications)
                  ..where(
                    (n) =>
                        n.type.equals(type) &
                        n.payload.equals(legacyPayload) &
                        n.dedupeKey.isNull(),
                  )
                  ..orderBy([(n) => OrderingTerm.desc(n.createdAt)])
                  ..limit(1))
                .get();

        if (legacyRows.isNotEmpty) {
          final changed =
              await (database.update(database.notifications)..where(
                    (n) =>
                        n.id.equals(legacyRows.first.id) & n.dedupeKey.isNull(),
                  ))
                  .write(
                    NotificationsCompanion(
                      dedupeKey: Value(dedupeKey),
                      deliveryStatus: const Value('sent'),
                    ),
                  );

          if (changed == 1) return null;

          final updatedRows =
              await (database.select(database.notifications)
                    ..where((n) => n.dedupeKey.equals(dedupeKey))
                    ..limit(1))
                  .get();

          if (updatedRows.isNotEmpty) {
            return claimExisting(updatedRows.first);
          }
        }
      }

      // ۳. رزرو رکورد جدید با تکیه بر Unique Index دیتابیس.
      await database
          .into(database.notifications)
          .insert(
            NotificationsCompanion.insert(
              title: title,
              body: body,
              type: type,
              payload: Value(payload),
              dedupeKey: Value(dedupeKey),
              deliveryStatus: const Value('pending'),
              createdAt: now,
            ),
            mode: InsertMode.insertOrIgnore,
          );

      final changesRows = await database
          .customSelect('SELECT changes() AS changed')
          .get();

      final inserted = changesRows.single.read<int>('changed') == 1;

      if (inserted) {
        final idRows = await database
            .customSelect('SELECT last_insert_rowid() AS id')
            .get();

        return idRows.single.read<int>('id');
      }

      // ۴. اگر Worker دیگری زودتر رزرو کرده، همان رکورد بررسی شود.
      final concurrentRows =
          await (database.select(database.notifications)
                ..where((n) => n.dedupeKey.equals(dedupeKey))
                ..limit(1))
              .get();

      if (concurrentRows.isNotEmpty) {
        return claimExisting(concurrentRows.first);
      }

      return null;
    });

    if (id != null) {
      notificationsTicker.value++;
    }

    return id;
  }

  /// ثبت وضعیت ارسال
  static Future<void> setDeliveryStatus({
    required int id,
    required String status,
  }) async {
    if (status != 'sent' && status != 'failed') {
      throw ArgumentError.value(
        status,
        'status',
        'Only sent or failed is allowed.',
      );
    }

    final changed =
        await (database.update(database.notifications)
              ..where((n) => n.id.equals(id)))
            .write(NotificationsCompanion(deliveryStatus: Value(status)));

    if (changed > 0) {
      notificationsTicker.value++;
    }
  }

  /// همه اعلان‌ها، جدیدترین اول
  static Stream<List<AppNotification>> watchAll() {
    final q = database.select(database.notifications)
      ..orderBy([(n) => OrderingTerm.desc(n.createdAt)]);

    return q.watch();
  }

  /// تعداد اعلان‌های خوانده‌نشده
  static Stream<int> watchUnreadCount() {
    final count = database.notifications.id.count();

    final q = database.selectOnly(database.notifications)
      ..addColumns([count])
      ..where(database.notifications.isRead.equals(false));

    return q.map((row) => row.read(count) ?? 0).watchSingle();
  }

  /// علامت‌گذاری اعلان به‌عنوان خوانده‌شده
  static Future<void> markAsRead(int id) async {
    await (database.update(database.notifications)
          ..where((n) => n.id.equals(id)))
        .write(const NotificationsCompanion(isRead: Value(true)));

    notificationsTicker.value++;
  }

  /// علامت‌گذاری همه به‌عنوان خوانده‌شده
  static Future<void> markAllAsRead() async {
    await database
        .update(database.notifications)
        .write(const NotificationsCompanion(isRead: Value(true)));

    notificationsTicker.value++;
  }

  /// حذف یک اعلان
  static Future<void> delete(int id) async {
    await (database.delete(
      database.notifications,
    )..where((n) => n.id.equals(id))).go();

    notificationsTicker.value++;
  }

  /// حذف همه اعلان‌ها
  static Future<void> clearAll() async {
    await database.delete(database.notifications).go();
    notificationsTicker.value++;
  }
}
