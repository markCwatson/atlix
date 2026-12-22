import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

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
  static const String subscriptionBoxName = 'subscription_state';
  static const String proActiveKey = 'pro_active';
  static const String proProductIdKey = 'pro_product_id';
  static const String proUpdatedAtKey = 'pro_updated_at';

  final InAppPurchase? _iapOverride;
  final Future<Box<dynamic>> Function()? _openBoxOverride;
  final Duration _reconcileSettleDuration;

  SubscriptionService({
    InAppPurchase? iap,
    Future<Box<dynamic>> Function()? openBox,
    Duration reconcileSettleDuration = const Duration(milliseconds: 1500),
  }) : _iapOverride = iap,
       _openBoxOverride = openBox,
       _reconcileSettleDuration = reconcileSettleDuration;

  InAppPurchase get _iap => _iapOverride ?? InAppPurchase.instance;

  StreamSubscription<List<PurchaseDetails>>? _sub;
  bool _disposed = false;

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

  /// Stream controller that emits the current Pro entitlement status whenever
  /// it changes (or when a purchase attempt finishes without unlocking Pro).
  final _statusController = StreamController<bool>.broadcast();
  Stream<bool> get statusStream => _statusController.stream;

  bool _isPro = false;
  bool get isPro => _isPro;

  String? _activeProductId;
  String? get activeProductId => _activeProductId;

  int _reconcileEpoch = 0;
  bool _sawActiveProInReconcile = false;
  Future<void>? _reconcileFuture;
  Future<void> _persistChain = Future<void>.value();

  /// Completes when the startup store reconciliation pass has finished.
  @visibleForTesting
  Future<void> get reconcileComplete => _reconcileFuture ?? Future<void>.value();

  /// Completes when all queued local persistence writes have finished.
  @visibleForTesting
  Future<void> flushPersistence() => _persistChain;

  Future<Box<dynamic>> _openBox() {
    if (_openBoxOverride != null) return _openBoxOverride();
    if (Hive.isBoxOpen(subscriptionBoxName)) {
      return Future<Box<dynamic>>.value(Hive.box<dynamic>(subscriptionBoxName));
    }
    return Hive.openBox<dynamic>(subscriptionBoxName);
  }

  /// Call once at app start.
  Future<void> init() async {
    // 1. Load cached entitlement immediately so offline restarts and first-frame
    //    UI reflect Pro status without waiting on the store.
    await _loadCachedEntitlement();

    // 2. Check store availability. If unavailable (e.g. offline), keep any
    //    cached Pro entitlement intact and return.
    try {
      storeAvailable = await _iap.isAvailable();
    } catch (e) {
      debugPrint('[IAP] Store availability check failed: $e');
      storeAvailable = false;
    }
    if (!storeAvailable) return;

    // 3. Listen for purchase updates BEFORE querying products or reconciling.
    _ensurePurchaseStreamSubscription();

    // 4. Load product details.
    try {
      await _loadProducts();
    } catch (e) {
      debugPrint('[IAP] Product load failed during init: $e');
    }

    // 5. Silently reconcile active entitlements with the store in the
    //    background so cold launches don't block runApp():
    //    - iOS (StoreKit 2): restorePurchases() iterates
    //      Transaction.currentEntitlements (no Apple ID prompt, works offline
    //      from StoreKit's signed local cache, returns only active subs).
    //    - Android (Google Play): restorePurchases() calls queryPurchases()
    //      (no UI prompt, returns only active subs).
    _reconcileFuture = _reconcileEntitlements();
    unawaited(_reconcileFuture);
  }

  Future<void> _loadCachedEntitlement() async {
    try {
      final box = await _openBox();
      final cached = box.get(proActiveKey) == true;
      if (cached) {
        _isPro = true;
        final storedId = box.get(proProductIdKey);
        _activeProductId = storedId is String ? storedId : null;
        debugPrint(
          '[IAP] Restored cached Pro entitlement (${_activeProductId ?? 'unknown'})',
        );
      }
    } catch (e) {
      debugPrint('[IAP] Failed to load cached entitlement: $e');
    }
  }

  void _queuePersist(bool isPro, {String? productId}) {
    _persistChain = _persistChain.then((_) async {
      try {
        final box = await _openBox();
        await box.put(proActiveKey, isPro);
        if (isPro) {
          if (productId != null) {
            await box.put(proProductIdKey, productId);
          }
        } else {
          await box.delete(proProductIdKey);
        }
        await box.put(
          proUpdatedAtKey,
          DateTime.now().toUtc().toIso8601String(),
        );
      } catch (e) {
        debugPrint('[IAP] Failed to persist entitlement: $e');
      }
    });
  }

  void _ensurePurchaseStreamSubscription() {
    if (_sub != null || _disposed) return;
    _sub = _iap.purchaseStream.listen(
      _onPurchaseUpdate,
      onError: (error) {
        debugPrint('[IAP] Purchase stream error: $error');
      },
    );
  }

  Future<void> _reconcileEntitlements() async {
    if (_disposed || !storeAvailable) return;
    final epoch = ++_reconcileEpoch;
    _sawActiveProInReconcile = false;

    try {
      await _iap.restorePurchases();
    } catch (e) {
      // Store query failed (e.g. billing service disconnected). Preserve the
      // cached entitlement rather than falsely downgrading the user.
      debugPrint('[IAP] Startup entitlement reconcile failed: $e');
      return;
    }

    // StoreKit 2 dispatches restored transactions asynchronously on @MainActor
    // after restorePurchases() completes. Wait briefly before concluding that
    // no active Pro entitlement exists.
    await Future<void>.delayed(_reconcileSettleDuration);

    if (_disposed || _reconcileEpoch != epoch) return;

    if (!_sawActiveProInReconcile && _isPro) {
      debugPrint(
        '[IAP] No active Pro entitlement reported by store; clearing cached status',
      );
      _setPro(false);
    }
  }

  /// Reload product details if initial load was empty or store was unavailable.
  Future<void> reload() async {
    storeAvailable = await _iap.isAvailable();
    if (!storeAvailable) return;
    _ensurePurchaseStreamSubscription();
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

    // Cancel any in-flight startup reconcile downgrade check while a new
    // purchase is underway.
    _reconcileEpoch++;
    final param = buildPurchaseParam(targetProduct);
    return _iap.buyNonConsumable(purchaseParam: param);
  }

  /// Restore previous purchases (e.g. after reinstall).
  Future<void> restore() async {
    _reconcileEpoch++;
    await _iap.restorePurchases();
  }

  bool _isActiveProPurchase(PurchaseDetails purchase) {
    if (!kProSubscriptionIds.contains(purchase.productID)) return false;
    if (purchase.status != PurchaseStatus.purchased &&
        purchase.status != PurchaseStatus.restored) {
      return false;
    }
    if (purchase is GooglePlayPurchaseDetails &&
        purchase.billingClientPurchase.purchaseState ==
            PurchaseStateWrapper.pending) {
      return false;
    }
    return true;
  }

  void _setPro(bool active, {String? productId}) {
    _isPro = active;
    _activeProductId = active ? (productId ?? _activeProductId) : null;
    _queuePersist(active, productId: _activeProductId);
    if (!_disposed && !_statusController.isClosed) {
      _statusController.add(active);
    }
  }

  void _onPurchaseUpdate(List<PurchaseDetails> purchases) {
    for (final purchase in purchases) {
      debugPrint(
        '[IAP] Purchase update: ${purchase.productID} '
        'status=${purchase.status} error=${purchase.error?.message}',
      );

      // Either monthly or yearly unlocks Pro
      if (_isActiveProPurchase(purchase)) {
        _sawActiveProInReconcile = true;
        _setPro(true, productId: purchase.productID);
        debugPrint('[IAP] ✓ Pro subscription active (${purchase.productID})');
      } else if (kProSubscriptionIds.contains(purchase.productID) &&
          (purchase.status == PurchaseStatus.canceled ||
              purchase.status == PurchaseStatus.error) &&
          !_isPro) {
        // Release any Purchasing spinner back to Free when a buy attempt is
        // canceled or fails.
        if (!_disposed && !_statusController.isClosed) {
          _statusController.add(false);
        }
      }

      // Complete pending purchases (required by the store APIs).
      if (purchase.pendingCompletePurchase) {
        unawaited(_iap.completePurchase(purchase));
      }
    }
  }

  void dispose() {
    _disposed = true;
    _reconcileEpoch++;
    _sub?.cancel();
    _sub = null;
    if (!_statusController.isClosed) {
      _statusController.close();
    }
  }
}
