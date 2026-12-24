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
}
