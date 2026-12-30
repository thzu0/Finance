/// Noxa Plus plan and entitlement policy.
///
/// Purchase authorization must come from a trusted provider that verifies the
/// store receipt on a backend. Do not persist a locally editable "is premium"
/// flag in SharedPreferences or grant access from a client-side purchase result.
enum NoxaPlusFeature {
  annualInsights,
  extendedPdfReports,
}

abstract interface class NoxaPlusEntitlementProvider {
  /// Returns true only after the store purchase has been verified and the
  /// entitlement is active on the trusted backend.
  Future<bool> hasActiveNoxaPlus();
}

class NoxaPlusAccess {
  NoxaPlusAccess({NoxaPlusEntitlementProvider? provider})
    : _provider = provider;

  static NoxaPlusAccess _instance = NoxaPlusAccess();

  /// The app uses a fail-closed instance until a verified provider is wired.
  static NoxaPlusAccess get instance => _instance;

  /// Configure this with a server-verified entitlement provider when the
  /// Cafe Bazaar / Myket billing flow and backend are ready.
  static void configureProvider(NoxaPlusEntitlementProvider provider) {
    _instance = NoxaPlusAccess(provider: provider);
  }

  final NoxaPlusEntitlementProvider? _provider;
  bool _hasPlus = false;

  bool get hasPlus => _hasPlus;

  /// All features in [NoxaPlusFeature] are Plus-only.
  bool canUse(NoxaPlusFeature feature) => switch (feature) {
    NoxaPlusFeature.annualInsights => _hasPlus,
    NoxaPlusFeature.extendedPdfReports => _hasPlus,
  };

  /// Refreshes the entitlement. Missing provider or verification errors never
  /// unlock paid functionality.
  Future<void> refresh() async {
    final provider = _provider;
    if (provider == null) {
      _hasPlus = false;
      return;
    }

    try {
      _hasPlus = await provider.hasActiveNoxaPlus();
    } catch (_) {
      _hasPlus = false;
      rethrow;
    }
  }
}

abstract final class NoxaPlusPricing {
  static const int monthlyPriceToman = 29000;
  static const int yearlyPriceToman = 249000;

  static const String monthlyProductId = 'noxa_plus_monthly';
  static const String yearlyProductId = 'noxa_plus_yearly';

  static const String monthlyPriceLabel = '۲۹٬۰۰۰ تومان';
  static const String yearlyPriceLabel = '۲۴۹٬۰۰۰ تومان';
}
