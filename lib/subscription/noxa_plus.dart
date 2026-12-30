/// Noxa Plus plan, feature trials, and entitlement policy.
///
/// Paid access is authorized only by a trusted provider that verifies store
/// receipts on a backend. Free trials are tracked separately in secure storage;
/// they are not a substitute for server-side subscription verification.
import 'package:finance/security/service/secure_store.dart';

enum NoxaPlusFeature {
  bankSmsImport,
  monthlyInsights,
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

  static NoxaPlusAccess get instance => _instance;

  static const Duration trialDuration = Duration(days: 30);

  static const String _bankSmsTrialKey =
      'noxa_trial_bank_sms_started_at_ms';
  static const String _monthlyInsightsTrialKey =
      'noxa_trial_monthly_insights_started_at_ms';

  /// Configure this with a server-verified entitlement provider when the
  /// Cafe Bazaar / Myket billing flow and backend are ready.
  static void configureProvider(NoxaPlusEntitlementProvider provider) {
    _instance = NoxaPlusAccess(provider: provider);
  }

  final NoxaPlusEntitlementProvider? _provider;
  bool _hasPlus = false;

  bool get hasPlus => _hasPlus;

  String? _trialKey(NoxaPlusFeature feature) => switch (feature) {
    NoxaPlusFeature.bankSmsImport => _bankSmsTrialKey,
    NoxaPlusFeature.monthlyInsights => _monthlyInsightsTrialKey,
    NoxaPlusFeature.annualInsights ||
    NoxaPlusFeature.extendedPdfReports => null,
  };

  int? _trialStartMillis(NoxaPlusFeature feature) {
    final key = _trialKey(feature);
    if (key == null) return null;
    final value = int.tryParse(SecureStore.instance.get(key));
    return value == null || value <= 0 ? null : value;
  }

  bool hasTrialStarted(NoxaPlusFeature feature) =>
      _trialStartMillis(feature) != null;

  /// Starts a feature's 30-day trial only on its first activation.
  /// Turning a feature off and on again never restarts its trial.
  Future<void> startTrialIfNeeded(
    NoxaPlusFeature feature, {
    DateTime? now,
  }) async {
    final key = _trialKey(feature);
    if (key == null || _hasPlus) return;

    final store = SecureStore.instance;
    await store.load();
    if (store.get(key).isNotEmpty) return;

    final startedAt = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await store.set(key, startedAt.toString());
  }

  bool canUse(NoxaPlusFeature feature, {DateTime? now}) {
    if (_hasPlus) return true;

    final startedAt = _trialStartMillis(feature);
    if (startedAt == null) return false;

    return isTrialActiveAt(startedAt, now: now);
  }

  /// Pure time check kept separate so the trial boundary can be unit-tested.
  static bool isTrialActiveAt(int startedAtMillis, {DateTime? now}) {
    if (startedAtMillis <= 0) return false;
    final startedAt = DateTime.fromMillisecondsSinceEpoch(startedAtMillis);
    return (now ?? DateTime.now()).isBefore(startedAt.add(trialDuration));
  }

  Duration? trialRemaining(
    NoxaPlusFeature feature, {
    DateTime? now,
  }) {
    final startedAt = _trialStartMillis(feature);
    if (startedAt == null) return null;

    final end = DateTime.fromMillisecondsSinceEpoch(
      startedAt,
    ).add(trialDuration);
    final remaining = end.difference(now ?? DateTime.now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  int? trialDaysRemaining(
    NoxaPlusFeature feature, {
    DateTime? now,
  }) {
    if (_hasPlus) return null;
    final remaining = trialRemaining(feature, now: now);
    if (remaining == null) return null;
    return (remaining.inSeconds / Duration.secondsPerDay).ceil();
  }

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
