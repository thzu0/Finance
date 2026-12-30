// Noxa Plus plan, feature trials, and verified subscription entitlement.
import 'package:finance/security/service/secure_store.dart';

enum NoxaPlusFeature {
  bankSmsImport,
  monthlyInsights,
  annualInsights,
  extendedPdfReports,
}

class NoxaPlusEntitlement {
  const NoxaPlusEntitlement({
    required this.active,
    this.productId,
    this.store,
    this.expiresAt,
    this.autoRenewing = false,
    this.checkedAt,
  });

  const NoxaPlusEntitlement.inactive()
    : active = false,
      productId = null,
      store = null,
      expiresAt = null,
      autoRenewing = false,
      checkedAt = null;

  final bool active;
  final String? productId;
  final String? store;
  final DateTime? expiresAt;
  final bool autoRenewing;
  final DateTime? checkedAt;

  bool isActiveAt(DateTime now) =>
      active && expiresAt != null && now.isBefore(expiresAt!);

  factory NoxaPlusEntitlement.fromJson(Map<String, dynamic> json) {
    final rawExpiry = json['expiresAt'];
    final expiry = rawExpiry is String
        ? DateTime.tryParse(rawExpiry)?.toLocal()
        : null;
    final rawChecked = json['checkedAt'];
    final checked = rawChecked is String
        ? DateTime.tryParse(rawChecked)?.toLocal()
        : null;

    return NoxaPlusEntitlement(
      active: json['hasPlus'] == true &&
          expiry != null &&
          DateTime.now().isBefore(expiry),
      productId: json['productId'] as String?,
      store: json['store'] as String?,
      expiresAt: expiry,
      autoRenewing: json['autoRenewing'] == true,
      checkedAt: checked,
    );
  }
}

abstract interface class NoxaPlusEntitlementProvider {
  /// Refreshes the store receipt(s) on the trusted backend and returns the
  /// entitlement currently valid for this installation.
  Future<NoxaPlusEntitlement> refreshEntitlement();
}

class NoxaPlusAccess {
  NoxaPlusAccess({this._provider});

  static NoxaPlusAccess _instance = NoxaPlusAccess();

  static NoxaPlusAccess get instance => _instance;

  static const Duration trialDuration = Duration(days: 30);

  static const String _bankSmsTrialKey =
      'noxa_trial_bank_sms_started_at_ms';
  static const String _monthlyInsightsTrialKey =
      'noxa_trial_monthly_insights_started_at_ms';

  static void configureProvider(NoxaPlusEntitlementProvider provider) {
    final current = _instance;
    if (identical(current._provider, provider)) return;

    // Replacing/reconfiguring the API provider must not discard a previously
    // verified entitlement while it is still within its store-reported expiry.
    final next = NoxaPlusAccess(provider: provider)
      .._entitlement = current._entitlement;
    _instance = next;
  }

  final NoxaPlusEntitlementProvider? _provider;
  NoxaPlusEntitlement _entitlement = const NoxaPlusEntitlement.inactive();

  NoxaPlusEntitlement get entitlement => _entitlement;
  bool get hasPlus => _entitlement.isActiveAt(DateTime.now());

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

  /// Starts a feature's 30-day trial only once. Disabling and re-enabling a
  /// feature, or clearing app preferences, does not restart this trial.
  Future<void> startTrialIfNeeded(
    NoxaPlusFeature feature, {
    DateTime? now,
  }) async {
    final key = _trialKey(feature);
    if (key == null) return;

    // Record the first real use even if the user already has Plus. Otherwise
    // someone could pay first and receive a fresh 30-day free period after the
    // paid subscription expires.
    final store = SecureStore.instance;
    await store.load();
    if (store.get(key).isNotEmpty) return;

    final startedAt = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await store.set(key, startedAt.toString());
  }

  bool canUse(NoxaPlusFeature feature, {DateTime? now}) {
    final at = now ?? DateTime.now();
    if (_entitlement.isActiveAt(at)) return true;

    final startedAt = _trialStartMillis(feature);
    if (startedAt == null) return false;
    return isTrialActiveAt(startedAt, now: at);
  }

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
    if (_entitlement.isActiveAt(now ?? DateTime.now())) return null;
    final remaining = trialRemaining(feature, now: now);
    if (remaining == null) return null;
    return (remaining.inSeconds / Duration.secondsPerDay).ceil();
  }

  /// The server response is the only source of paid access. If refresh fails,
  /// no new access is granted; an already verified response remains bounded by
  /// its store-reported expiry time.
  Future<void> refresh() async {
    final provider = _provider;
    if (provider == null) {
      _entitlement = const NoxaPlusEntitlement.inactive();
      return;
    }

    try {
      final result = await provider.refreshEntitlement();
      _entitlement = result;
    } catch (_) {
      if (!_entitlement.isActiveAt(DateTime.now())) {
        _entitlement = const NoxaPlusEntitlement.inactive();
      }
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
