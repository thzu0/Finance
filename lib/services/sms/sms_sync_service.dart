import 'package:finance/database/app_setting.dart';
import 'package:finance/database/card_service.dart';
import 'package:finance/database/database_provider.dart';
import 'package:finance/sms/bank_sms_parser.dart';
import 'package:finance/sms/sms_parser.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_sms_inbox/flutter_sms_inbox.dart';
import 'package:permission_handler/permission_handler.dart';

class SmsSyncService {
  SmsSyncService._();

  static bool _running = false;

  static bool isAtOrAfterCursor(DateTime? date, int cursor) {
    return date != null && date.millisecondsSinceEpoch >= cursor;
  }

  /// بار اول چند روز عقب‌تر پیامک‌ها خوانده شوند (۰ = همه‌ی پیامک‌ها)
  static const int _firstRunDays = 365;

  static int get _firstRunTs => _firstRunDays == 0
      ? 0
      : DateTime.now()
            .subtract(const Duration(days: _firstRunDays))
            .millisecondsSinceEpoch;

  /// فرستنده‌ی پیامک بدون حساسیت به حروف بزرگ/کوچک و فاصله مقایسه می‌شود.
  static bool senderMatches(String? address, String selected) =>
      address != null &&
      address.trim().toLowerCase() == selected.trim().toLowerCase();

  /// پردازش ترتیبی پیامک‌ها با ذخیره‌ی مکان‌نما پس از هر پیامک موفق.
  ///
  /// اگر Import یا پردازش یک پیامک exception بدهد، batch متوقف می‌شود و
  /// مکان‌نما جلوتر از آخرین پیامک موفق نمی‌رود تا پیامک ناموفق دوباره بررسی شود.
  @visibleForTesting
  static Future<int> processBatch<T>({
    required Iterable<T> messages,
    required int initialCursor,
    required DateTime Function(T message) timestampOf,
    required Future<bool> Function(T message) importMessage,
    required Future<void> Function(int cursor) persistCursor,
    void Function(T message, Object error, StackTrace stackTrace)? onError,
  }) async {
    var added = 0;
    var newest = initialCursor;

    for (final message in messages) {
      final timestamp = timestampOf(message).millisecondsSinceEpoch;

      try {
        if (await importMessage(message)) added++;
      } catch (error, stackTrace) {
        onError?.call(message, error, stackTrace);
        break;
      }

      if (timestamp > newest) newest = timestamp;
      await persistCursor(newest);
    }

    return added;
  }

  /// بعد از عوض شدن فرستنده یا ۴ رقم حساب صدا بزن تا پیامک‌های قبلی
  /// دوباره با تنظیم جدید بررسی شوند (تکراری‌ها با smsId ثبت نمی‌شوند).
  static Future<void> resetCursor() =>
      AppSettings.instance.set('sms_last_ts', _firstRunTs);

  /// فرستنده‌هایی که در اینباکس پیامک تراکنشی دارند، به ترتیب تعداد.
  /// null یعنی دسترسی پیامک داده نشد.
  static Future<List<({String address, int count})>?> discoverSenders() async {
    if (!await Permission.sms.isGranted &&
        !(await Permission.sms.request()).isGranted) {
      return null;
    }

    final messages = await SmsQuery().querySms(count: 1000);
    final counts = <String, int>{};

    for (final m in messages) {
      final address = m.address?.trim();

      if (address == null || address.isEmpty) continue;
      if (parseBankSms(m.body ?? '') == null) continue;

      counts[address] = (counts[address] ?? 0) + 1;
    }

    return [for (final e in counts.entries) (address: e.key, count: e.value)]
      ..sort((a, b) => b.count.compareTo(a.count));
  }

  /// پیامک‌های جدید را می‌خواند و تراکنش ثبت می‌کند.
  /// تعداد تراکنش‌های جدید را برمی‌گرداند.
  static Future<int> sync() async {
    if (_running) return 0;

    _running = true;

    try {
      // پاک‌سازی پیامک‌های تجزیه‌نشده قدیمی.
      // حتی در صورت غیرفعال بودن SMS Sync نیز انجام می‌شود.
      try {
        final deleted = await cleanupExpiredUnparsedSms();

        if (deleted > 0) {
          debugPrint(
            '[SmsSync] Deleted $deleted expired unparsed SMS record(s).',
          );
        }
      } catch (e, st) {
        // خطای پاک‌سازی نباید جلوی دریافت پیامک‌های جدید را بگیرد.
        debugPrint('[SmsSync] Expired SMS cleanup failed: $e');
        debugPrintStack(stackTrace: st);
      }

      final cards = CardService.instance;

      if (!cards.hasCard() || !cards.isSmsParsingEnabled()) return 0;
      if (!await Permission.sms.isGranted) return 0;

      final sender = cards.getSmsSender();

      if (sender.isEmpty) return 0;

      final last4 = cards.getSmsAccountLast4();

      final s = AppSettings.instance;
      final since = s.get<int>('sms_last_ts', _firstRunTs);

      // فقط پیامک‌های فرستنده‌ی انتخاب‌شده
      final all = await SmsQuery().querySms(address: sender);

      // فقط پیامک‌های جدید، از قدیم به جدید
      final fresh =
          all
              .where(
                (m) =>
                    isAtOrAfterCursor(m.date, since) &&
                    senderMatches(m.address, sender),
              )
              .toList()
            ..sort((a, b) => a.date!.compareTo(b.date!));

      final added = await processBatch(
        messages: fresh,
        initialCursor: since,
        timestampOf: (message) => message.date!,
        importMessage: (message) => importSmsForBank(
          sender,
          message.body ?? '',
          receivedAt: message.date!,
          sender: message.address ?? sender,
          accountLast4Filter: last4,
        ),
        persistCursor: (cursor) => s.set('sms_last_ts', cursor),
        onError: (message, error, stackTrace) {
          final ts = message.date!.millisecondsSinceEpoch;
          // متن خام پیامک عمداً در لاگ نوشته نمی‌شود.
          debugPrint(
            '[SmsSync] Failed to import message from $sender at $ts: $error',
          );
          debugPrintStack(stackTrace: stackTrace);
        },
      );

      if (fresh.isNotEmpty) {
        transactionsTicker.value++;
      }

      return added;
    } catch (e, st) {
      debugPrint('[SmsSync] sync() failed: $e');
      debugPrintStack(stackTrace: st);

      return 0;
    } finally {
      _running = false;
    }
  }
}
