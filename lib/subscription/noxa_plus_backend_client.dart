import 'dart:convert';

import 'package:finance/security/service/secure_store.dart';
import 'package:finance/subscription/noxa_plus.dart';
import 'package:http/http.dart' as http;

/// Small HTTP client for the Noxa billing API.
///
/// Configure with:
/// --dart-define=NOXA_PLUS_API_BASE_URL=https://billing.example.com
class NoxaPlusBackendClient implements NoxaPlusEntitlementProvider {
  NoxaPlusBackendClient({http.Client? client})
    : _client = client ?? http.Client();

  static const String _configuredBaseUrl = String.fromEnvironment(
    'NOXA_PLUS_API_BASE_URL',
  );

  final http.Client _client;

  bool get isConfigured => _configuredBaseUrl.trim().isNotEmpty;

  Uri _uri(String path) {
    final raw = _configuredBaseUrl.trim();
    if (raw.isEmpty) {
      throw StateError(
        'Noxa Plus backend URL is missing. Set NOXA_PLUS_API_BASE_URL.',
      );
    }
    final base = Uri.tryParse(raw);
    if (base == null ||
        !base.hasAuthority ||
        (base.scheme != 'https' &&
            !(base.scheme == 'http' &&
                (base.host == 'localhost' || base.host == '127.0.0.1')))) {
      throw StateError('Noxa Plus API must use HTTPS.');
    }
    return base.replace(
      path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}$path',
      query: null,
      fragment: null,
    );
  }

  Future<String> _installationId() async {
    return SecureStore.instance.getOrCreateInstallationId();
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final id = await _installationId();
    final uri = _uri(path);
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'X-Installation-Id': id,
    };
    final request = http.Request(method, uri)..headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);

    final streamed = await _client.send(request).timeout(
      const Duration(seconds: 20),
    );
    final response = await http.Response.fromStream(streamed);
    Map<String, dynamic> decoded = <String, dynamic>{};
    if (response.body.isNotEmpty) {
      final value = jsonDecode(response.body);
      if (value is Map<String, dynamic>) decoded = value;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded['detail'] is String
          ? decoded['detail'] as String
          : 'Noxa Plus server returned ${response.statusCode}.';
      throw NoxaPlusBackendException(
        message,
        statusCode: response.statusCode,
      );
    }
    return decoded;
  }

  @override
  Future<NoxaPlusEntitlement> refreshEntitlement() async {
    await _request('POST', '/v1/billing/refresh');
    final response = await _request('GET', '/v1/billing/entitlement');
    return NoxaPlusEntitlement.fromJson(response);
  }


  Future<Map<String, bool>> getCapabilities() async {
    final response = await _request('GET', '/v1/billing/capabilities');
    return {
      'bazaarSubscriptions': response['bazaarSubscriptions'] == true,
      'myketSubscriptions': response['myketSubscriptions'] == true,
    };
  }

  Future<void> verifyPurchase({
    required String store,
    required String productId,
    required String purchaseToken,
  }) async {
    await _request(
      'POST',
      '/v1/billing/verify',
      body: {
        'store': store,
        'productId': productId,
        'purchaseToken': purchaseToken,
      },
    );
  }

  Future<NoxaPlusEntitlement> restorePurchases({
    required List<({String store, String productId, String purchaseToken})>
        purchases,
  }) async {
    await _request(
      'POST',
      '/v1/billing/restore',
      body: {
        'purchases': [
          for (final purchase in purchases)
            {
              'store': purchase.store,
              'productId': purchase.productId,
              'purchaseToken': purchase.purchaseToken,
            },
        ],
      },
    );
    return refreshEntitlement();
  }

  void close() => _client.close();
}

class NoxaPlusBackendException implements Exception {
  const NoxaPlusBackendException(
    this.message, {
    this.statusCode,
  });

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}
