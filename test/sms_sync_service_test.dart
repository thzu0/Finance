import 'package:finance/services/sms/sms_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SMS sync cursor', () {
    final cursor = DateTime(2026, 10, 11, 12).millisecondsSinceEpoch;

    test('پیامک قدیمی‌تر از مکان‌نما رد می‌شود', () {
      final date = DateTime.fromMillisecondsSinceEpoch(cursor - 1);

      expect(SmsSyncService.isAtOrAfterCursor(date, cursor), isFalse);
    });

    test('پیامک با زمان دقیقاً برابر مکان‌نما پذیرفته می‌شود', () {
      final date = DateTime.fromMillisecondsSinceEpoch(cursor);

      expect(SmsSyncService.isAtOrAfterCursor(date, cursor), isTrue);
    });

    test('پیامک جدیدتر از مکان‌نما پذیرفته می‌شود', () {
      final date = DateTime.fromMillisecondsSinceEpoch(cursor + 1);

      expect(SmsSyncService.isAtOrAfterCursor(date, cursor), isTrue);
    });

    test('تاریخ null رد می‌شود', () {
      expect(SmsSyncService.isAtOrAfterCursor(null, cursor), isFalse);
    });
  });

  group('SMS sync batch cursor recovery', () {
    test('در خطای Import مکان‌نما جلوتر از آخرین پیامک موفق نمی‌رود', () async {
      final attempted = <int>[];
      final savedCursors = <int>[];
      final failedMessages = <int>[];

      final added = await SmsSyncService.processBatch<int>(
        messages: [1, 2, 3],
        initialCursor: 0,
        timestampOf: (message) =>
            DateTime.fromMillisecondsSinceEpoch(message * 1000),
        importMessage: (message) async {
          attempted.add(message);
          if (message == 2) throw StateError('temporary database failure');
          return message == 1;
        },
        persistCursor: (cursor) async {
          savedCursors.add(cursor);
        },
        onError: (message, error, stackTrace) {
          failedMessages.add(message);
        },
      );

      expect(added, 1);
      expect(attempted, [1, 2]);
      expect(savedCursors, [1000]);
      expect(failedMessages, [2]);
    });

    test('پیامک غیرقابل‌پارس بدون exception مکان‌نما را متوقف نمی‌کند', () async {
      final savedCursors = <int>[];

      final added = await SmsSyncService.processBatch<int>(
        messages: [1, 2],
        initialCursor: 0,
        timestampOf: (message) =>
            DateTime.fromMillisecondsSinceEpoch(message * 1000),
        importMessage: (message) async => false,
        persistCursor: (cursor) async {
          savedCursors.add(cursor);
        },
      );

      expect(added, 0);
      expect(savedCursors, [1000, 2000]);
    });
  });

  group('SMS sender matching', () {
    test('فرستنده یکسان پذیرفته می‌شود', () {
      expect(SmsSyncService.senderMatches('Bank', 'Bank'), isTrue);
    });

    test('حروف بزرگ و کوچک تفاوتی ندارند', () {
      expect(SmsSyncService.senderMatches('BANK', 'bank'), isTrue);
    });

    test('فاصله ابتدا و انتها نادیده گرفته می‌شود', () {
      expect(SmsSyncService.senderMatches(' Bank ', 'Bank'), isTrue);
    });

    test('فرستنده متفاوت رد می‌شود', () {
      expect(SmsSyncService.senderMatches('Bank1', 'Bank2'), isFalse);
    });

    test('آدرس null رد می‌شود', () {
      expect(SmsSyncService.senderMatches(null, 'Bank'), isFalse);
    });
  });
}
