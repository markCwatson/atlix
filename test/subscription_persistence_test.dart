import 'dart:async';
import 'dart:io';

import 'package:atlix/blocs/subscription_cubit.dart';
import 'package:atlix/services/subscription_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

class _FakeInAppPurchase implements InAppPurchase {
  bool available;
  final List<ProductDetails> catalog;
  final StreamController<List<PurchaseDetails>> controller =
      StreamController<List<PurchaseDetails>>.broadcast();
  final List<PurchaseDetails> completedPurchases = [];
  int restoreCalls = 0;
  int buyCalls = 0;

  Future<void> Function(_FakeInAppPurchase iap)? onRestore;
  Future<bool> Function(_FakeInAppPurchase iap, PurchaseParam param)? onBuy;

  _FakeInAppPurchase({
    this.available = true,
    List<ProductDetails>? catalog,
  }) : catalog = catalog ?? _defaultCatalog();

  static List<ProductDetails> _defaultCatalog() => [
    ProductDetails(
      id: kProYearlySubscriptionId,
      title: 'Atlix Pro Yearly',
      description: 'Annual subscription',
      price: '\$12.99',
      rawPrice: 12.99,
      currencyCode: 'USD',
    ),
    ProductDetails(
      id: kProMonthlySubscriptionId,
      title: 'Atlix Pro Monthly',
      description: 'Monthly subscription',
      price: '\$2.99',
      rawPrice: 2.99,
      currencyCode: 'USD',
    ),
  ];

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => controller.stream;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<ProductDetailsResponse> queryProductDetails(
    Set<String> identifiers,
  ) async {
    final found = catalog.where((p) => identifiers.contains(p.id)).toList();
    final foundIds = found.map((p) => p.id).toSet();
    return ProductDetailsResponse(
      productDetails: found,
      notFoundIDs: identifiers.difference(foundIds).toList(),
    );
  }

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    buyCalls++;
    if (onBuy != null) {
      return onBuy!(this, purchaseParam);
    }
    return true;
  }

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async => true;

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {
    completedPurchases.add(purchase);
  }

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    restoreCalls++;
    if (onRestore != null) {
      await onRestore!(this);
    }
  }

  @override
  Future<String> countryCode() async => 'US';

  @override
  T getPlatformAddition<T extends InAppPurchasePlatformAddition?>() {
    throw UnimplementedError();
  }

  Future<void> close() => controller.close();
}

PurchaseDetails _makePurchase({
  required String productId,
  required PurchaseStatus status,
  bool pendingComplete = true,
}) {
  final details = PurchaseDetails(
    purchaseID: 'tx_$productId',
    productID: productId,
    verificationData: PurchaseVerificationData(
      localVerificationData: 'local',
      serverVerificationData: 'server',
      source: 'app_store',
    ),
    transactionDate: DateTime.now().millisecondsSinceEpoch.toString(),
    status: status,
  );
  details.pendingCompletePurchase = pendingComplete;
  return details;
}

GooglePlayPurchaseDetails _makePlayPurchase({
  required String productId,
  required PurchaseStatus status,
  required PurchaseStateWrapper purchaseState,
}) {
  return GooglePlayPurchaseDetails(
    purchaseID: 'gpa_$productId',
    productID: productId,
    verificationData: PurchaseVerificationData(
      localVerificationData: '{}',
      serverVerificationData: 'token',
      source: 'google_play',
    ),
    transactionDate: DateTime.now().millisecondsSinceEpoch.toString(),
    billingClientPurchase: PurchaseWrapper(
      orderId: 'GPA.1234',
      packageName: 'dev.markcwatson.atlix',
      purchaseTime: DateTime.now().millisecondsSinceEpoch,
      purchaseToken: 'token',
      signature: 'sig',
      products: [productId],
      isAutoRenewing: true,
      originalJson: '{}',
      isAcknowledged: true,
      purchaseState: purchaseState,
    ),
    status: status,
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('atlix_sub_test_');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'annual subscription persists across cold app restart (repro)',
    () async {
      // Session 1: user subscribes to the annual plan
      final iap1 = _FakeInAppPurchase();
      iap1.onBuy = (iap, param) async {
        iap.controller.add([
          _makePurchase(
            productId: param.productDetails.id,
            status: PurchaseStatus.purchased,
          ),
        ]);
        return true;
      };

      final service1 = SubscriptionService(
        iap: iap1,
        reconcileSettleDuration: const Duration(milliseconds: 20),
      );
      await service1.init();
      await service1.reconcileComplete;

      final cubit1 = SubscriptionCubit(service1);
      await cubit1.load();
      expect(cubit1.isPro, isFalse);

      await cubit1.purchase(productId: kProYearlySubscriptionId);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await service1.flushPersistence();

      expect(service1.isPro, isTrue);
      expect(service1.activeProductId, kProYearlySubscriptionId);
      expect(cubit1.isPro, isTrue);
      expect(iap1.completedPurchases, hasLength(1));

      // Simulate closing the app completely (dispose + close Hive boxes)
      await cubit1.close();
      service1.dispose();
      await iap1.close();
      await Hive.close();

      // Session 2: cold restart 20s later. Store does NOT emit past purchases
      // automatically on purchaseStream until restorePurchases() is called.
      Hive.init(tempDir.path);
      final iap2 = _FakeInAppPurchase();
      iap2.onRestore = (iap) async {
        // Mirror StoreKit 2's async @MainActor dispatch after completion
        scheduleMicrotask(() {
          iap.controller.add([
            _makePurchase(
              productId: kProYearlySubscriptionId,
              status: PurchaseStatus.restored,
              pendingComplete: false,
            ),
          ]);
        });
      };

      final service2 = SubscriptionService(
        iap: iap2,
        reconcileSettleDuration: const Duration(milliseconds: 30),
      );
      await service2.init();

      final cubit2 = SubscriptionCubit(service2);
      await cubit2.load();

      // Immediately Pro on frame 1 from persisted Hive cache
      expect(service2.isPro, isTrue);
      expect(cubit2.isPro, isTrue);

      // Still Pro after startup store reconciliation completes
      await service2.reconcileComplete;
      await service2.flushPersistence();
      expect(iap2.restoreCalls, 1);
      expect(service2.isPro, isTrue);
      expect(cubit2.isPro, isTrue);

      await cubit2.close();
      service2.dispose();
      await iap2.close();
    },
  );

  test(
    'monthly subscription persists across cold app restart',
    () async {
      final iap1 = _FakeInAppPurchase();
      final service1 = SubscriptionService(
        iap: iap1,
        reconcileSettleDuration: const Duration(milliseconds: 20),
      );
      await service1.init();
      await service1.reconcileComplete;

      iap1.controller.add([
        _makePurchase(
          productId: kProMonthlySubscriptionId,
          status: PurchaseStatus.purchased,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await service1.flushPersistence();
      expect(service1.isPro, isTrue);

      service1.dispose();
      await iap1.close();
      await Hive.close();

      Hive.init(tempDir.path);
      final iap2 = _FakeInAppPurchase();
      iap2.onRestore = (iap) async {
        iap.controller.add([
          _makePurchase(
            productId: kProMonthlySubscriptionId,
            status: PurchaseStatus.restored,
            pendingComplete: false,
          ),
        ]);
      };

      final service2 = SubscriptionService(
        iap: iap2,
        reconcileSettleDuration: const Duration(milliseconds: 30),
      );
      await service2.init();
      expect(service2.isPro, isTrue);
      await service2.reconcileComplete;
      expect(service2.isPro, isTrue);
      expect(service2.activeProductId, kProMonthlySubscriptionId);

      service2.dispose();
      await iap2.close();
    },
  );

  test(
    'fresh install with empty local cache unlocks Pro via startup reconciliation',
    () async {
      final iap = _FakeInAppPurchase();
      iap.onRestore = (fake) async {
        Future<void>.delayed(const Duration(milliseconds: 10), () {
          fake.controller.add([
            _makePurchase(
              productId: kProYearlySubscriptionId,
              status: PurchaseStatus.restored,
              pendingComplete: false,
            ),
          ]);
        });
      };

      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 40),
      );
      await service.init();

      final cubit = SubscriptionCubit(service);
      await cubit.load();
      expect(cubit.isPro, isFalse);

      await service.reconcileComplete;
      await service.flushPersistence();

      expect(service.isPro, isTrue);
      expect(cubit.isPro, isTrue);

      // Verify Hive persisted the restored entitlement
      final box = Hive.box<dynamic>(SubscriptionService.subscriptionBoxName);
      expect(box.get(SubscriptionService.proActiveKey), isTrue);
      expect(
        box.get(SubscriptionService.proProductIdKey),
        kProYearlySubscriptionId,
      );

      await cubit.close();
      service.dispose();
      await iap.close();
    },
  );

  test(
    'expired or revoked subscription downgrades cached Pro to Free on reconcile',
    () async {
      final box = await Hive.openBox<dynamic>(
        SubscriptionService.subscriptionBoxName,
      );
      await box.put(SubscriptionService.proActiveKey, true);
      await box.put(
        SubscriptionService.proProductIdKey,
        kProYearlySubscriptionId,
      );

      // Store succeeds on restorePurchases() but returns NO active entitlements
      final iap = _FakeInAppPurchase();
      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 30),
      );
      await service.init();

      final cubit = SubscriptionCubit(service);
      await cubit.load();
      expect(cubit.isPro, isTrue);

      await service.reconcileComplete;
      await service.flushPersistence();

      expect(service.isPro, isFalse);
      expect(cubit.isPro, isFalse);
      expect(cubit.state, isA<SubscriptionFree>());
      expect(box.get(SubscriptionService.proActiveKey), isFalse);
      expect(box.get(SubscriptionService.proProductIdKey), isNull);

      await cubit.close();
      service.dispose();
      await iap.close();
    },
  );

  test(
    'offline cold launch preserves cached Pro when store is unavailable',
    () async {
      final box = await Hive.openBox<dynamic>(
        SubscriptionService.subscriptionBoxName,
      );
      await box.put(SubscriptionService.proActiveKey, true);
      await box.put(
        SubscriptionService.proProductIdKey,
        kProYearlySubscriptionId,
      );

      final iap = _FakeInAppPurchase(available: false);
      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 20),
      );
      await service.init();
      await service.reconcileComplete;

      final cubit = SubscriptionCubit(service);
      await cubit.load();

      expect(service.storeAvailable, isFalse);
      expect(service.isPro, isTrue);
      expect(cubit.isPro, isTrue);
      expect(iap.restoreCalls, 0);

      await cubit.close();
      service.dispose();
      await iap.close();
    },
  );

  test(
    'reconciliation error preserves cached Pro instead of falsely downgrading',
    () async {
      final box = await Hive.openBox<dynamic>(
        SubscriptionService.subscriptionBoxName,
      );
      await box.put(SubscriptionService.proActiveKey, true);

      final iap = _FakeInAppPurchase();
      iap.onRestore = (_) async => throw Exception('Billing unavailable');

      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 20),
      );
      await service.init();

      final cubit = SubscriptionCubit(service);
      await cubit.load();

      await service.reconcileComplete;
      await service.flushPersistence();

      expect(service.isPro, isTrue);
      expect(cubit.isPro, isTrue);
      expect(box.get(SubscriptionService.proActiveKey), isTrue);

      await cubit.close();
      service.dispose();
      await iap.close();
    },
  );

  test(
    'purchase initiated during startup reconcile window is not downgraded',
    () async {
      final iap = _FakeInAppPurchase();
      iap.onBuy = (fake, param) async {
        fake.controller.add([
          _makePurchase(
            productId: param.productDetails.id,
            status: PurchaseStatus.purchased,
          ),
        ]);
        return true;
      };

      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 80),
      );
      await service.init();

      final cubit = SubscriptionCubit(service);
      await cubit.load();

      // Buy while the empty startup reconcile is still settling
      await cubit.purchase(productId: kProYearlySubscriptionId);
      await service.reconcileComplete;
      await service.flushPersistence();

      expect(service.isPro, isTrue);
      expect(cubit.isPro, isTrue);

      await cubit.close();
      service.dispose();
      await iap.close();
    },
  );

  test(
    'manual restore unlocks Pro and persists to Hive',
    () async {
      final iap = _FakeInAppPurchase();
      var allowRestore = false;
      iap.onRestore = (fake) async {
        if (!allowRestore) return;
        fake.controller.add([
          _makePurchase(
            productId: kProYearlySubscriptionId,
            status: PurchaseStatus.restored,
            pendingComplete: false,
          ),
        ]);
      };

      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 20),
      );
      await service.init();
      await service.reconcileComplete;

      final cubit = SubscriptionCubit(service);
      await cubit.load();
      expect(cubit.isPro, isFalse);

      allowRestore = true;
      await cubit.restore();
      await service.flushPersistence();

      expect(service.isPro, isTrue);
      expect(cubit.isPro, isTrue);

      await cubit.close();
      service.dispose();
      await iap.close();
    },
  );

  test(
    'Google Play pending purchase does not unlock Pro',
    () async {
      final iap = _FakeInAppPurchase();
      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 20),
      );
      await service.init();
      await service.reconcileComplete;

      iap.controller.add([
        _makePlayPurchase(
          productId: kProYearlySubscriptionId,
          status: PurchaseStatus.restored,
          purchaseState: PurchaseStateWrapper.pending,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await service.flushPersistence();

      expect(service.isPro, isFalse);

      service.dispose();
      await iap.close();
    },
  );

  test(
    'canceled purchase returns SubscriptionCubit from Purchasing to Free',
    () async {
      final iap = _FakeInAppPurchase();
      iap.onBuy = (fake, param) async {
        scheduleMicrotask(() {
          fake.controller.add([
            _makePurchase(
              productId: param.productDetails.id,
              status: PurchaseStatus.canceled,
              pendingComplete: false,
            ),
          ]);
        });
        return true;
      };

      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 20),
      );
      await service.init();
      await service.reconcileComplete;

      final cubit = SubscriptionCubit(service);
      await cubit.load();

      await cubit.purchase(productId: kProYearlySubscriptionId);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(cubit.state, isA<SubscriptionFree>());
      expect(cubit.isPro, isFalse);

      await cubit.close();
      service.dispose();
      await iap.close();
    },
  );

  test(
    'closing SubscriptionCubit does not dispose shared SubscriptionService',
    () async {
      final iap = _FakeInAppPurchase();
      final service = SubscriptionService(
        iap: iap,
        reconcileSettleDuration: const Duration(milliseconds: 20),
      );
      await service.init();
      await service.reconcileComplete;

      final cubit1 = SubscriptionCubit(service);
      await cubit1.load();
      await cubit1.close();

      // Re-attaching a new cubit (e.g. after AppRestarter) still receives updates
      final cubit2 = SubscriptionCubit(service);
      await cubit2.load();
      iap.controller.add([
        _makePurchase(
          productId: kProYearlySubscriptionId,
          status: PurchaseStatus.purchased,
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(cubit2.isPro, isTrue);

      await cubit2.close();
      service.dispose();
      await iap.close();
    },
  );
}
