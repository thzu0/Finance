import 'package:finance/subscription/noxa_plus.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeEntitlementProvider implements NoxaPlusEntitlementProvider {
  _FakeEntitlementProvider(this.result);

  final NoxaPlusEntitlement result;

  @override
  Future<NoxaPlusEntitlement> refreshEntitlement() async => result;
}

void main() {
  group('NoxaPlusEntitlement', () {
    test('only grants access while the server-reported expiry is in future', () {
      final expiry = DateTime(2027, 1, 1);
      final active = NoxaPlusEntitlement(
        active: true,
        expiresAt: expiry,
      );

      expect(active.isActiveAt(DateTime(2026, 12, 31, 23, 59)), isTrue);
      expect(active.isActiveAt(expiry), isFalse);
    });

    test('does not trust an active response without an expiry', () {
      const result = NoxaPlusEntitlement(active: true);
      expect(result.isActiveAt(DateTime(2026, 12, 30)), isFalse);
    });

    test('does not treat an expired server response as active', () {
      final result = NoxaPlusEntitlement(
        active: true,
        expiresAt: DateTime(2026, 12, 1),
      );
      expect(result.isActiveAt(DateTime(2026, 12, 30)), isFalse);
    });

    test('decodes server entitlement response', () {
      final result = NoxaPlusEntitlement.fromJson({
        'hasPlus': true,
        'productId': 'noxa_plus_yearly',
        'store': 'bazaar',
        'expiresAt': '2027-12-01T10:00:00Z',
        'autoRenewing': true,
        'checkedAt': '2026-12-30T10:00:00Z',
      });

      expect(result.active, isTrue);
      expect(result.productId, 'noxa_plus_yearly');
      expect(result.store, 'bazaar');
      expect(result.autoRenewing, isTrue);
      expect(result.expiresAt, isNotNull);
    });
  });

  group('NoxaPlusAccess', () {
    test('feature trials are exactly 30 days', () {
      expect(
        NoxaPlusAccess.trialDuration,
        const Duration(days: 30),
      );
    });

    test('trial expires at the exact 30-day boundary', () {
      final start = DateTime(2026, 12, 1).millisecondsSinceEpoch;
      expect(
        NoxaPlusAccess.isTrialActiveAt(
          start,
          now: DateTime(2026, 12, 30, 23, 59),
        ),
        isTrue,
      );
      expect(
        NoxaPlusAccess.isTrialActiveAt(
          start,
          now: DateTime(2026, 12, 31),
        ),
        isFalse,
      );
    });

    test('missing trial start is not considered active', () {
      expect(
        NoxaPlusAccess.isTrialActiveAt(
          0,
          now: DateTime(2026, 12, 30),
        ),
        isFalse,
      );
    });

    test('remains locked without a verified provider', () async {
      final access = NoxaPlusAccess();
      await access.refresh();

      expect(access.hasPlus, isFalse);
      expect(access.canUse(NoxaPlusFeature.annualInsights), isFalse);
      expect(access.canUse(NoxaPlusFeature.extendedPdfReports), isFalse);
    });

    test('uses the verified provider entitlement', () async {
      final access = NoxaPlusAccess(
        provider: _FakeEntitlementProvider(
          NoxaPlusEntitlement(
            active: true,
            expiresAt: DateTime.now().add(const Duration(days: 1)),
          ),
        ),
      );

      await access.refresh();

      expect(access.hasPlus, isTrue);
      expect(access.canUse(NoxaPlusFeature.annualInsights), isTrue);
    });
  });
}
