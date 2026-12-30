import 'package:flutter_test/flutter_test.dart';
import 'package:finance/subscription/noxa_plus.dart';

class _FakeEntitlementProvider implements NoxaPlusEntitlementProvider {
  _FakeEntitlementProvider(this.active);

  final bool active;

  @override
  Future<bool> hasActiveNoxaPlus() async => active;
}

void main() {
  group('NoxaPlusAccess', () {
    test('fails closed when no verified entitlement provider is configured', () async {
      final access = NoxaPlusAccess();

      await access.refresh();

      expect(access.hasPlus, isFalse);
      expect(access.canUse(NoxaPlusFeature.annualInsights), isFalse);
      expect(access.canUse(NoxaPlusFeature.extendedPdfReports), isFalse);
    });

    test('grants Plus features only when the provider confirms an active plan', () async {
      final access = NoxaPlusAccess(
        provider: _FakeEntitlementProvider(true),
      );

      await access.refresh();

      expect(access.hasPlus, isTrue);
      expect(access.canUse(NoxaPlusFeature.annualInsights), isTrue);
      expect(access.canUse(NoxaPlusFeature.extendedPdfReports), isTrue);
    });

    test('keeps Plus features locked when the provider says the plan is inactive', () async {
      final access = NoxaPlusAccess(
        provider: _FakeEntitlementProvider(false),
      );

      await access.refresh();

      expect(access.hasPlus, isFalse);
      expect(access.canUse(NoxaPlusFeature.annualInsights), isFalse);
    });
  });
}
