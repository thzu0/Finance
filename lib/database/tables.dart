import 'package:drift/drift.dart';

class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get icon => text()();
  TextColumn get color => text()(); // مثلاً '#FF5733'
  TextColumn get type => text()(); // 'income' یا 'expense'
}

@TableIndex(name: 'transactions_sms_id', columns: {#smsId}, unique: true)
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  RealColumn get amount => real()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  DateTimeColumn get date => dateTime()();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get type => text()(); // 'income' یا 'expense'

  /// منبع تراکنش: 'sms' یا 'manual'
  TextColumn get source => text().nullable()();
  TextColumn get bankName => text().nullable()();

  /// فقط ۴ رقم آخر حساب/کارت
  TextColumn get accountLast4 => text().nullable()();

  /// مانده‌ی بعد از تراکنش (ریال)
  IntColumn get balanceAfterRial => integer().nullable()();

  /// ترکیب فرستنده + زمان + هش متن پیامک
  TextColumn get smsId => text().nullable()();
}

class Budgets extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get categoryId =>
      integer().nullable().references(Categories, #id)();
  RealColumn get amount => real()();
  TextColumn get period => text()();
  DateTimeColumn get startDate => dateTime()();
  DateTimeColumn get endDate => dateTime().nullable()();
}

/// اعلان‌های درون‌برنامه‌ای
@DataClassName('AppNotification')
@TableIndex(
  name: 'notifications_dedupe_key',
  columns: {#dedupeKey},
  unique: true,
)
class Notifications extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get title => text()();

  TextColumn get body => text()();

  /// نوع اعلان: budget / sms / daily / weekly / monthly / tips / system
  TextColumn get type => text()();

  /// اطلاعات اضافی اعلان، مانند JSON یا شناسه بودجه
  TextColumn get payload => text().nullable()();

  /// شناسه یکتای رویداد برای جلوگیری از ثبت و ارسال تکراری
  /// برای اعلان‌های قدیمی و اعلان‌های بدون شناسه، NULL می‌ماند.
  TextColumn get dedupeKey => text().nullable()();

  /// pending: رزرو شده و هنوز ارسال تأیید نشده
  /// sent: ارسال با موفقیت به پلاگین سیستم‌عامل تحویل شده
  /// failed: تلاش برای ارسال ناموفق بوده
  ///
  /// رکوردهای قدیمی به‌صورت پیش‌فرض sent در نظر گرفته می‌شوند.
  TextColumn get deliveryStatus => text().withDefault(const Constant('sent'))();

  /// خوانده شده یا نه
  BoolColumn get isRead => boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt => dateTime()();
}

/// پیامک‌های فرستنده‌ی انتخاب‌شده که شبیه تراکنش بودند ولی پارس نشدند
@DataClassName('UnparsedSms')
class UnparsedSmsMessages extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// همان smsId تراکنش‌ها؛ برای جلوگیری از تکرار
  TextColumn get smsId => text().unique()();

  TextColumn get sender => text()();
  TextColumn get body => text()();
  DateTimeColumn get receivedAt => dateTime()();
}
