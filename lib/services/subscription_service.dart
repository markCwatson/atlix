import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'paywall_copy.dart';
import 'store_offers.dart';

/// Manages subscription state via App Store / Google Play.
///
/// Product IDs — registered in App Store Connect / Google Play Console:
/// - atlix_pro_monthly ($2.99/mo with 1-week free trial)
/// - atlix_pro_yearly ($12.99/yr with 1-week free trial; savings vs monthly shown dynamically)
const String kProMonthlySubscriptionId = 'atlix_pro_monthly';
const String kProYearlySubscriptionId = 'atlix_pro_yearly';
const Set<String> kProSubscriptionIds = {
  kProYearlySubscriptionId,
  kProMonthlySubscriptionId,
};

/// Backwards compatibility alias for monthly ID.
const String kProSubscriptionId = kProMonthlySubscriptionId;

class SubscriptionService {
  final InAppPurchase _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _sub;

  /// Whether the store is available on this device.
  bool storeAvailable = false;

  /// Map of loaded product details keyed by product ID.
  final Map<String, ProductDetails> products = {};

  /// Monthly subscription product details.
  ProductDetails? proMonthlyProduct;

  /// Yearly subscription product details.
  ProductDetails? proYearlyProduct;

  /// Primary product (defaults to yearly if available, otherwise monthly).
  ProductDetails? get proProduct => proYearlyProduct ?? proMonthlyProduct;

  /// Stream controller that emits `true` when the user has an active sub.
  final _statusController = StreamController<bool>.broadcast();
  Stream<bool> get statusStream => _statusController.stream;

  bool _isPro = false;
  bool get isPro => _isPro;

  /// Call once at app start.
  Future<void> init() async {
    storeAvailable = await _iap.isAvailable();
    if (!storeAvailable) return;

    // Listen for purchase updates BEFORE querying products
    _sub = _iap.purchaseStream.listen(
      _onPurchaseUpdate,
      onError: (error) {
        debugPrint('[IAP] Purchase stream error: $error');
      },
    );

    await _loadProducts();
  }

  /// Reload product details if initial load was empty or store was unavailable.
  Future<void> reload() async {
    storeAvailable = await _iap.isAvailable();
    if (!storeAvailable) return;
    await _loadProducts();
  }

  Future<void> _loadProducts() async {
    final response = await _iap.queryProductDetails(kProSubscriptionIds);
    // Google Play returns one entry per offer for each product ID; pick the
    // trial offer (or base plan) explicitly instead of letting the last one win.
    final byId = <String, List<ProductDetails>>{};
    for (final p in response.productDetails) {
      byId.putIfAbsent(p.id, () => []).add(p);
    }
    for (final entry in byId.entries) {
      final p = selectOffer(entry.value);
      products[p.id] = p;
      if (p.id == kProMonthlySubscriptionId) {
        proMonthlyProduct = p;
      } else if (p.id == kProYearlySubscriptionId) {
        proYearlyProduct = p;
      }
      debugPrint('[IAP] Product loaded: ${p.id} — ${p.price}');
    }
  }

  /// Initiate a purchase flow for the given [productId] (or default primary product).
  Future<bool> buy({String? productId}) async {
    if (!storeAvailable) {
      throw StateError(PaywallCopy.current.serviceUnavailable);
    }

    final targetId =
        productId ??
        (proYearlyProduct != null
            ? kProYearlySubscriptionId
            : kProMonthlySubscriptionId);
    final targetProduct = products[targetId] ?? proProduct;

    if (targetProduct == null) {
      throw StateError(PaywallCopy.current.productNotLoaded);
    }

    final param = buildPurchaseParam(targetProduct);
    return _iap.buyNonConsumable(purchaseParam: param);
  }

  /// Restore previous purchases (e.g. after reinstall).
  Future<void> restore() async {
    await _iap.restorePurchases();
  }

  void _onPurchaseUpdate(List<PurchaseDetails> purchases) {
    for (final purchase in purchases) {
      debugPrint(
        '[IAP] Purchase update: ${purchase.productID} '
        'status=${purchase.status} error=${purchase.error?.message}',
      );

      // Either monthly or yearly unlocks Pro
      if (purchase.productID == kProMonthlySubscriptionId ||
          purchase.productID == kProYearlySubscriptionId) {
        if (purchase.status == PurchaseStatus.purchased ||
            purchase.status == PurchaseStatus.restored) {
          _isPro = true;
          _statusController.add(true);
          debugPrint('[IAP] ✓ Pro subscription active (${purchase.productID})');
        }
      }

      // Complete pending purchases (required by the store APIs).
      if (purchase.pendingCompletePurchase) {
        _iap.completePurchase(purchase);
      }
    }
  }

  void dispose() {
    _sub?.cancel();
    _statusController.close();
  }
}
