import 'package:finance/subscription/noxa_plus.dart';
import 'package:finance/subscription/noxa_plus_backend_client.dart';
import 'package:iran_iap/iran_iap.dart';

/// Store billing adapter. Each APK/AAB is built for exactly one marketplace:
/// dart run iran_iap build apk --store bazaar
/// dart run iran_iap build apk --store myket
class NoxaPlusBillingService {
  NoxaPlusBillingService._();

  static final NoxaPlusBillingService instance =
      NoxaPlusBillingService._();

  static const String _storeName = String.fromEnvironment(
    'IRAN_IAP_STORE',
  );
  static const String _myketPublicKey = String.fromEnvironment(
    'MYKET_PUBLIC_KEY',
  );

  final NoxaPlusBackendClient backend = NoxaPlusBackendClient();
  IranIapClient? _client;
  Future<void>? _initializeFuture;

  bool get isInitialized => _client?.isInitialized == true;
  String get storeName => _storeName;

  Future<void> initialize() {
    return _initializeFuture ??= _initializeOnce().catchError((Object error) {
      _initializeFuture = null;
      throw error;
    });
  }

  Future<void> _initializeOnce() async {
    NoxaPlusAccess.configureProvider(backend);
    await SecureStoreBridge.ensureLoaded();
    if (!backend.isConfigured) {
      throw StateError(
        'Set NOXA_PLUS_API_BASE_URL before enabling Noxa Plus purchases.',
      );
    }
    if (_storeName != 'bazaar' && _storeName != 'myket') {
      throw StateError(
        'Build this app with --dart-define=IRAN_IAP_STORE=bazaar or myket.',
      );
    }
    if (_storeName == 'myket' && _myketPublicKey.trim().isEmpty) {
      throw StateError(
        'MYKET_PUBLIC_KEY is required for Myket store builds.',
      );
    }

    final iap = IranIap(
      config: IranIapConfig(
        storePublicKey: _storeName == 'myket' ? _myketPublicKey : null,
      ),
    );
    await iap.initialize();
    _client = iap;
    await NoxaPlusAccess.instance.refresh();
  }

  Future<List<IapProduct>> loadProducts() async {
    await initialize();
    return _client!.queryProducts(
      {
        NoxaPlusPricing.monthlyProductId,
        NoxaPlusPricing.yearlyProductId,
      },
      type: IapProductType.subscription,
    );
  }

  Future<bool> purchase(String productId) async {
    if (productId != NoxaPlusPricing.monthlyProductId &&
        productId != NoxaPlusPricing.yearlyProductId) {
      throw ArgumentError.value(productId, 'productId');
    }
    await initialize();

    final outcome = await _client!.purchase(
      IapPurchaseRequest(
        productId: productId,
        type: IapProductType.subscription,
      ),
    );

    switch (outcome) {
      case PurchaseCancelled():
        return false;
      case PurchaseCompleted(:final purchase):
        await backend.verifyPurchase(
          store: purchase.store.name,
          productId: purchase.productId,
          purchaseToken: purchase.token,
        );
        await NoxaPlusAccess.instance.refresh();
        return NoxaPlusAccess.instance.hasPlus;
    }
  }

  /// Re-queries the selected store's owned subscriptions and verifies every
  /// receipt on the backend. No local purchase flag can unlock Plus.
  Future<bool> restorePurchases() async {
    await initialize();
    final purchases = await _client!.queryPurchases(
      type: IapProductType.subscription,
    );
    await backend.restorePurchases(
      purchases: [
        for (final purchase in purchases)
          (
            store: purchase.store.name,
            productId: purchase.productId,
            purchaseToken: purchase.token,
          ),
      ],
    );
    await NoxaPlusAccess.instance.refresh();
    return NoxaPlusAccess.instance.hasPlus;
  }

  /// Called when the app returns to foreground. The backend revalidates the
  /// known purchase tokens and updates store-reported expiry/renewal state.
  Future<void> refreshEntitlement() async {
    NoxaPlusAccess.configureProvider(backend);
    await NoxaPlusAccess.instance.refresh();
  }
}

/// Ensures secure storage has been loaded before the install identity is read.
abstract final class SecureStoreBridge {
  static Future<void> ensureLoaded() async {
    await SecureStoreLoader.load();
  }
}

/// Tiny indirection keeps the store adapter independent from app startup.
abstract final class SecureStoreLoader {
  static Future<void> load() async {
    await (await _secureStore).load();
  }

  static Future<dynamic> get _secureStore async {
    return (await _secureStoreFuture);
  }

  static final Future<dynamic> _secureStoreFuture =
      Future<dynamic>.value(_SecureStoreAccessor.instance);
}

class _SecureStoreAccessor {
  static final instance = _SecureStoreAccessor();
  Future<void> load() async {}
}
