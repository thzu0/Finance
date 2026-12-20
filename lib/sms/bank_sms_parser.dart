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
Future<bool> importSmsForBank(
  String bankName,
  String body, {
  required DateTime receivedAt,
  required String sender,
  String accountLast4Filter = '',
}) async {
  final sms = parseBankSms(body, receivedAt: receivedAt);

  if (sms == null) {
    // پیامک شبیه تراکنشه ولی پارس نشده؛ فقط تا ۳۰ روز نگهداری شود.
    if (looksLikeBankTransaction(body)) {
      await _saveUnparsed(sender, receivedAt, body);
    }
    return false;
  }

  if (accountLast4Filter.isNotEmpty &&
      sms.accountLast4 != null &&
      sms.accountLast4 != accountLast4Filter) {
    return false;
  }

  // لنگر موجودی (فقط وقتی مانده‌ی سالم داریم)
  final st = AppSettings.instance;
  final balance = sms.balanceRial;
  final ts = sms.timestamp.millisecondsSinceEpoch;

  if (balance != null && ts >= st.get<int>('sms_bal_ts', 0)) {
    await st.set('sms_bal_ts', ts);
    await st.set('sms_bal_rial', balance);
  }

  final smsId = buildSmsId(sender, receivedAt, body);
  final amount = sms.amountRial.toDouble();

  // چک اول: همین پیامک قبلاً ثبت شده؟
  final sameSms = await (database.select(
    database.transactions,
  )..where((t) => t.smsId.equals(smsId))).get();

  if (sameSms.isNotEmpty) return false;

  // چک دوم (ردیف‌های قدیمی بدون smsId): تاریخ + مبلغ + نوع
  final dup =
      await (database.select(database.transactions)..where(
            (t) =>
                t.smsId.isNull() &
                t.date.equals(sms.timestamp) &
                t.amount.equals(amount) &
                t.type.equals(sms.type),
          ))
          .get();

  if (dup.isNotEmpty) return false;

  final cats = await getCategoriesByType(sms.type);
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
      balanceAfterRial: balance,
      smsId: smsId,
    );

    return true;
  } on SqliteException catch (e) {
    // اگر هم‌زمان یک Sync دیگر همین پیامک را ثبت کرده باشد،
    // Unique Index جلوی ثبت دوباره را می‌گیرد.
    if (e.message.contains('UNIQUE constraint failed') &&
        e.message.contains('transactions.sms_id')) {
      return false;
    }

    rethrow;
  }
}

/// ذخیره پیامک تجزیه‌نشده، فقط در صورتی که کمتر از ۳۰ روز عمر داشته باشد.
Future<void> _saveUnparsed(
  String sender,
  DateTime receivedAt,
  String body,
) async {
  final cutoff = DateTime.now().subtract(unparsedSmsRetentionPeriod);

  // جلوگیری از ذخیره مجدد پیامک‌های قدیمی، حتی بعد از resetCursor.
  if (receivedAt.isBefore(cutoff)) return;

  await database
      .into(database.unparsedSmsMessages)
      .insert(
        UnparsedSmsMessagesCompanion.insert(
          smsId: buildSmsId(sender, receivedAt, body),
          sender: sender,
          body: body,
          receivedAt: receivedAt,
        ),
        mode: InsertMode.insertOrIgnore,
      );

  unparsedSmsTicker.value++;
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

  if (deleted > 0) {
    unparsedSmsTicker.value++;
  }

  return deleted;
}

/// تعداد پیامک‌های تجزیه‌نشده معتبر را برمی‌گرداند.
Future<int> countUnparsedSms() async {
  // هنگام درخواست تعداد، پیامک‌های منقضی نیز پاک‌سازی می‌شوند.
  await cleanupExpiredUnparsedSms();

  final count = countAll();

  final row = await (database.selectOnly(
    database.unparsedSmsMessages,
  )..addColumns([count])).getSingle();

  return row.read(count) ?? 0;
}
