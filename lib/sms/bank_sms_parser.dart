import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:finance/database/app_database.dart';
import 'package:finance/database/app_setting.dart';
import 'package:finance/database/database_provider.dart';
import 'package:finance/database/seed_categories.dart';
import 'package:finance/database/transaction_repository.dart';
import 'package:finance/sms/sms_parser.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

/// حداکثر مدت نگهداری متن خام پیامک‌های تجزیه‌نشده
const Duration unparsedSmsRetentionPeriod = Duration(days: 30);

/// وابستگی حداقلی تنظیمات مورد استفاده‌ی پردازش پیامک.
///
/// پیاده‌سازی واقعی از AppSettings استفاده می‌کند و تست‌ها می‌توانند
/// حافظه‌ای باشند تا هیچ فایلی از تنظیمات کاربر خوانده یا تغییر داده نشود.
abstract interface class SmsSettingsStore {
  int getInt(String key, int fallback);

  Future<void> setBalanceAnchor({
    required int timestamp,
    required int balanceRial,
  });
}

class _AppSettingsSmsSettingsStore implements SmsSettingsStore {
  const _AppSettingsSmsSettingsStore();

  @override
  int getInt(String key, int fallback) =>
      AppSettings.instance.get<int>(key, fallback);

  @override
  Future<void> setBalanceAnchor({
    required int timestamp,
    required int balanceRial,
  }) => AppSettings.instance.setAll({
    'sms_bal_ts': timestamp,
    'sms_bal_rial': balanceRial,
  });
}

/// شناسه‌ی یکتای پیامک: فرستنده + زمان دریافت + هش متن (نه SmsMessage.id)
String buildSmsId(String sender, DateTime receivedAt, String body) {
  final hash = sha1.convert(utf8.encode(body)).toString().substring(0, 16);
  return '$sender|${receivedAt.millisecondsSinceEpoch}|$hash';
}

/// یک پیامک رو پارس می‌کنه و اگه تکراری نبود ثبت می‌کنه.
/// true یعنی تراکنش جدید ثبت شد.
///
/// [bankName] همون فرستنده‌ی انتخاب‌شده‌ست.
/// [accountLast4Filter] خالی یعنی فیلتر حساب خاموشه؛ وگرنه پیامکی که شناسه‌ی
/// حسابش با این مقدار فرق داره رد می‌شه (پیامک بدون شناسه قبول می‌شه).
///
/// پارامترهای Override فقط برای تست هستند؛ وقتی ارسال نشوند، رفتار اپ مثل
/// قبل و با دیتابیس و تنظیمات اصلی باقی می‌ماند.
Future<bool> importSmsForBank(
  String bankName,
  String body, {
  required DateTime receivedAt,
  required String sender,
  String accountLast4Filter = '',
  AppDatabase? databaseOverride,
  SmsSettingsStore? settingsOverride,
}) async {
  if (databaseOverride != null && settingsOverride == null) {
    throw ArgumentError(
      'settingsOverride is required when databaseOverride is provided.',
    );
  }

  final db = databaseOverride ?? database;
  final settings = settingsOverride ?? const _AppSettingsSmsSettingsStore();
  final sms = parseBankSms(body, receivedAt: receivedAt);

  if (sms == null) {
    // پیامک شبیه تراکنشه ولی پارس نشده؛ فقط تا ۳۰ روز نگهداری شود.
    if (looksLikeBankTransaction(body)) {
      await _saveUnparsed(
        sender,
        receivedAt,
        body,
        databaseOverride: databaseOverride,
      );
    }
    return false;
  }

  if (accountLast4Filter.isNotEmpty &&
      sms.accountLast4 != null &&
      sms.accountLast4 != accountLast4Filter) {
    return false;
  }

  final smsId = buildSmsId(sender, receivedAt, body);
  final amount = sms.amountRial.toDouble();

  // چک اول: همین پیامک قبلاً ثبت شده؟
  final sameSms = await (db.select(
    db.transactions,
  )..where((t) => t.smsId.equals(smsId))).get();

  if (sameSms.isNotEmpty) {
    // ممکن است تراکنش در اجرای قبلی ذخیره شده باشد اما نوشتن تنظیمات موجودی
    // شکست خورده باشد؛ در این حالت تکمیل لنگر امن و idempotent است.
    await _updateBalanceAnchor(sms, settings);
    return false;
  }

  // چک دوم (ردیف‌های قدیمی بدون smsId): تاریخ + مبلغ + نوع
  final dup =
      await (db.select(db.transactions)..where(
            (t) =>
                t.smsId.isNull() &
                t.date.equals(sms.timestamp) &
                t.amount.equals(amount) &
                t.type.equals(sms.type),
          ))
          .get();

  if (dup.isNotEmpty) return false;

  final cats = await getCategoriesByType(
    sms.type,
    databaseOverride: db,
  );
  if (cats.isEmpty) return false;

  final cat = cats.firstWhere(
    (c) => c.name == 'سایر' || c.name == 'سایر درآمدها',
    orElse: () => cats.first,
  );

  try {
    await addTransaction(
      amount: amount,
      categoryId: cat.id,
      date: sms.timestamp,
      type: sms.type,
      note: 'پیامک $bankName',
      source: 'sms',
      bankName: bankName,
      accountLast4: sms.accountLast4,
      balanceAfterRial: sms.balanceRial,
      smsId: smsId,
      databaseOverride: databaseOverride,
    );
  } on SqliteException catch (e) {
    // اگر هم‌زمان یک Sync دیگر همین پیامک را ثبت کرده باشد،
    // Unique Index جلوی ثبت دوباره را می‌گیرد.
    if (e.message.contains('UNIQUE constraint failed') &&
        e.message.contains('transactions.sms_id')) {
      return false;
    }

    rethrow;
  }

  // تراکنش ثبت شده؛ حالا لنگر موجودی را با ترتیب قابل بازیابی ذخیره کن.
  await _updateBalanceAnchor(sms, settings);

  return true;
}

/// نوشتن مانده قبل از timestamp باعث می‌شود timestamp نقش نشانگر تکمیل را
/// داشته باشد. اگر نوشتن timestamp شکست بخورد، اجرای مجدد می‌تواند آن را
/// از مسیر تشخیص همان smsId تکمیل کند.
Future<void> _updateBalanceAnchor(
  ParsedSms sms,
  SmsSettingsStore settings,
) async {
  final balance = sms.balanceRial;
  if (balance == null) return;

  final ts = sms.timestamp.millisecondsSinceEpoch;
  final storedTs = settings.getInt('sms_bal_ts', 0);
  final storedBalance = settings.getInt('sms_bal_rial', 0);

  if (ts > storedTs || (ts == storedTs && balance != storedBalance)) {
    await settings.setBalanceAnchor(
      timestamp: ts,
      balanceRial: balance,
    );
  }
}

/// ذخیره پیامک تجزیه‌نشده، فقط در صورتی که کمتر از ۳۰ روز عمر داشته باشد.
Future<void> _saveUnparsed(
  String sender,
  DateTime receivedAt,
  String body, {
  AppDatabase? databaseOverride,
}) async {
  final db = databaseOverride ?? database;
  final cutoff = DateTime.now().subtract(unparsedSmsRetentionPeriod);

  // جلوگیری از ذخیره مجدد پیامک‌های قدیمی، حتی بعد از resetCursor.
  if (receivedAt.isBefore(cutoff)) return;

  await db
      .into(db.unparsedSmsMessages)
      .insert(
        UnparsedSmsMessagesCompanion.insert(
          smsId: buildSmsId(sender, receivedAt, body),
          sender: sender,
          body: body,
          receivedAt: receivedAt,
        ),
        mode: InsertMode.insertOrIgnore,
      );

  if (databaseOverride == null) {
    unparsedSmsTicker.value++;
  }
}

/// حذف پیامک‌های تجزیه‌نشده قدیمی‌تر از ۳۰ روز.
///
/// فقط جدول پیامک‌های تجزیه‌نشده تغییر می‌کند؛
/// تراکنش‌های ثبت‌شده و پیامک‌های موجود در گوشی دست‌نخورده می‌مانند.
Future<int> cleanupExpiredUnparsedSms({
  DateTime? now,
  AppDatabase? databaseOverride,
}) async {
  final db = databaseOverride ?? database;
  final cutoff = (now ?? DateTime.now()).subtract(unparsedSmsRetentionPeriod);

  final deleted = await (db.delete(
    db.unparsedSmsMessages,
  )..where((sms) => sms.receivedAt.isSmallerThanValue(cutoff))).go();

  if (deleted > 0 && databaseOverride == null) {
    unparsedSmsTicker.value++;
  }

  return deleted;
}

/// تعداد پیامک‌های تجزیه‌نشده معتبر را برمی‌گرداند.
Future<int> countUnparsedSms({AppDatabase? databaseOverride}) async {
  final db = databaseOverride ?? database;

  // هنگام درخواست تعداد، پیامک‌های منقضی نیز پاک‌سازی می‌شوند.
  await cleanupExpiredUnparsedSms(databaseOverride: databaseOverride);

  final count = db.unparsedSmsMessages.id.count();
  final row = await (db.selectOnly(
    db.unparsedSmsMessages,
  )..addColumns([count])).getSingle();

  return row.read(count) ?? 0;
}
