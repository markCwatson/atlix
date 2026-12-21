import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import 'package:atlix/blocs/subscription_cubit.dart';
import 'package:atlix/services/store_offers.dart';
import 'package:atlix/services/subscription_service.dart';
import 'package:atlix/widgets/upgrade_sheet.dart';

ProductDetails _ios(
  String id,
  String price,
  double raw, {
  String symbol = '\$',
  String code = 'USD',
}) => ProductDetails(
  id: id,
  title: 'Atlix Pro',
  description: 'd',
  price: price,
  rawPrice: raw,
  currencyCode: code,
  currencySymbol: symbol,
);

PricingPhaseWrapper _phase(String price, int micros, String period) =>
    PricingPhaseWrapper(
      billingCycleCount: 0,
      billingPeriod: period,
      formattedPrice: price,
      priceAmountMicros: micros,
      priceCurrencyCode: 'USD',
      recurrenceMode: RecurrenceMode.infiniteRecurring,
    );

/// A Google Play subscription entry. With [trial], the first phase is "Free"
/// (so the product's own rawPrice is 0), like the offers the paywall buys.
GooglePlayProductDetails _play(
  String id,
  String price,
  int micros,
  String period, {
  bool trial = false,
}) {
  final phases = [
    if (trial) _phase('Free', 0, 'P1W'),
    _phase(price, micros, period),
  ];
  final entries = GooglePlayProductDetails.fromProductDetails(
    ProductDetailsWrapper(
      description: 'd',
      name: 'Atlix Pro',
      productId: id,
      productType: ProductType.subs,
      subscriptionOfferDetails: [
        SubscriptionOfferDetailsWrapper(
          basePlanId: 'base',
          offerId: trial ? 'free-trial' : null,
          offerTags: const [],
          offerIdToken: 'token',
          pricingPhases: phases,
        ),
      ],
      title: 'Atlix Pro',
    ),
  );
  return entries.single;
}

/// Cubit with a fixed state, so the sheet renders without touching the store.
class _FakeCubit extends Cubit<SubscriptionState> implements SubscriptionCubit {
  _FakeCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pumpSheet(
  WidgetTester tester, {
  ProductDetails? yearly,
  ProductDetails? monthly,
}) async {
  final cubit = _FakeCubit(
    SubscriptionFree(
      product: yearly ?? monthly,
      yearlyProduct: yearly,
      monthlyProduct: monthly,
    ),
  );
  // Provide the cubit above the navigator so the modal sheet can read it.
  await tester.pumpWidget(
    BlocProvider<SubscriptionCubit>.value(
      value: cubit,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showUpgradeBottomSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  group('fallback prices', () {
    test('yearly fallback is \$12.99 and monthly stays \$2.99', () {
      expect(kFallbackYearlyPrice, '\$12.99');
      expect(kFallbackMonthlyPrice, '\$2.99');
      expect(kFallbackYearlySavingsPercent, 64);
    });
  });

  group('yearlySavingsPercent', () {
    test('falls back to 64 when prices are missing', () {
      expect(yearlySavingsPercent(), 64);
      expect(yearlySavingsPercent(monthlyRaw: 2.99), 64);
      expect(yearlySavingsPercent(yearlyRaw: 12.99), 64);
    });

    test('\$12.99/yr vs \$2.99/mo is 64%', () {
      expect(yearlySavingsPercent(monthlyRaw: 2.99, yearlyRaw: 12.99), 64);
    });

    test('old \$19.99/yr vs \$2.99/mo was 44%', () {
      expect(yearlySavingsPercent(monthlyRaw: 2.99, yearlyRaw: 19.99), 44);
    });

    test('computes dynamically from other live prices', () {
      // 24.99 / (4.99 * 12 = 59.88) -> 58.3% -> 58
      expect(yearlySavingsPercent(monthlyRaw: 4.99, yearlyRaw: 24.99), 58);
      // 9.99 / (0.99 * 12 = 11.88) -> 15.9% -> 16
      expect(yearlySavingsPercent(monthlyRaw: 0.99, yearlyRaw: 9.99), 16);
    });

    test('falls back when the yearly plan is not cheaper or prices are 0', () {
      expect(yearlySavingsPercent(monthlyRaw: 0, yearlyRaw: 12.99), 64);
      expect(yearlySavingsPercent(monthlyRaw: 2.99, yearlyRaw: 0), 64);
      expect(yearlySavingsPercent(monthlyRaw: 1.00, yearlyRaw: 12.99), 64);
    });
  });

  group('live products', () {
    test('iOS products use rawPrice', () {
      final m = _ios(kProMonthlySubscriptionId, '\$2.99', 2.99);
      final y = _ios(kProYearlySubscriptionId, '\$12.99', 12.99);
      expect(recurringRawPriceOf(y), 12.99);
      expect(
        yearlySavingsPercentForProducts(monthlyProduct: m, yearlyProduct: y),
        64,
      );
      final y2 = _ios(kProYearlySubscriptionId, '\$19.99', 19.99);
      expect(
        yearlySavingsPercentForProducts(monthlyProduct: m, yearlyProduct: y2),
        44,
      );
    });

    test('falls back when only one product is loaded', () {
      final y = _ios(kProYearlySubscriptionId, '\$12.99', 12.99);
      expect(yearlySavingsPercentForProducts(yearlyProduct: y), 64);
      expect(yearlySavingsPercentForProducts(), 64);
    });

    test('Play trial offers use the recurring phase, not the free phase', () {
      final m = _play(
        kProMonthlySubscriptionId,
        '\$2.99',
        2990000,
        'P1M',
        trial: true,
      );
      final y = _play(
        kProYearlySubscriptionId,
        '\$12.99',
        12990000,
        'P1Y',
        trial: true,
      );
      expect(m.rawPrice, 0); // first phase is the free trial
      expect(recurringRawPriceOf(m), closeTo(2.99, 1e-9));
      expect(recurringRawPriceOf(y), closeTo(12.99, 1e-9));
      expect(
        yearlySavingsPercentForProducts(monthlyProduct: m, yearlyProduct: y),
        64,
      );
    });

    test('Play base plans work too', () {
      final m = _play(kProMonthlySubscriptionId, '\$2.99', 2990000, 'P1M');
      final y = _play(kProYearlySubscriptionId, '\$19.99', 19990000, 'P1Y');
      expect(
        yearlySavingsPercentForProducts(monthlyProduct: m, yearlyProduct: y),
        44,
      );
    });
  });

  group('yearlyPerMonthPriceOf', () {
    test('offline fallback is \$1.08', () {
      expect(yearlyPerMonthPriceOf(null), '\$1.08');
    });

    test('iOS USD price', () {
      expect(
        yearlyPerMonthPriceOf(_ios(kProYearlySubscriptionId, '\$12.99', 12.99)),
        '\$1.08',
      );
    });

    test('keeps localized symbol and decimal comma', () {
      final y = _ios(
        kProYearlySubscriptionId,
        '12,99 €',
        12.99,
        symbol: '€',
        code: 'EUR',
      );
      expect(yearlyPerMonthPriceOf(y), '1,08 €');
    });

    test('Play trial offer uses the recurring price', () {
      final y = _play(
        kProYearlySubscriptionId,
        '\$12.99',
        12990000,
        'P1Y',
        trial: true,
      );
      expect(yearlyPerMonthPriceOf(y), '\$1.08');
    });
  });

  group('upgrade sheet', () {
    testWidgets('shows live prices, dynamic savings and per-month cost', (
      tester,
    ) async {
      await _pumpSheet(
        tester,
        yearly: _ios(kProYearlySubscriptionId, '\$12.99', 12.99),
        monthly: _ios(kProMonthlySubscriptionId, '\$2.99', 2.99),
      );
      expect(find.text('\$12.99 / year'), findsWidgets);
      expect(find.text('\$2.99 / month'), findsOneWidget);
      expect(find.text('SAVE 64%'), findsOneWidget);
      expect(
        find.text('1-week free trial included  •  \$1.08/mo'),
        findsOneWidget,
      );
      expect(find.textContaining('44%'), findsNothing);
      expect(find.textContaining('19.99'), findsNothing);
    });

    testWidgets('savings badge follows live prices', (tester) async {
      await _pumpSheet(
        tester,
        yearly: _ios(kProYearlySubscriptionId, '\$19.99', 19.99),
        monthly: _ios(kProMonthlySubscriptionId, '\$2.99', 2.99),
      );
      expect(find.text('SAVE 44%'), findsOneWidget);
    });

    testWidgets('Play trial offers show the recurring yearly price', (
      tester,
    ) async {
      await _pumpSheet(
        tester,
        yearly: _play(
          kProYearlySubscriptionId,
          '\$12.99',
          12990000,
          'P1Y',
          trial: true,
        ),
        monthly: _play(
          kProMonthlySubscriptionId,
          '\$2.99',
          2990000,
          'P1M',
          trial: true,
        ),
      );
      expect(find.text('\$12.99 / year'), findsWidgets);
      expect(find.text('SAVE 64%'), findsOneWidget);
      expect(
        find.text('1-week free trial included  •  \$1.08/mo'),
        findsOneWidget,
      );
    });

    testWidgets('only yearly loaded: price live, savings falls back to 64%', (
      tester,
    ) async {
      await _pumpSheet(
        tester,
        yearly: _ios(kProYearlySubscriptionId, '\$12.99', 12.99),
      );
      expect(find.text('\$12.99 / year'), findsWidgets);
      expect(find.text('\$2.99 / month'), findsOneWidget);
      expect(find.text('SAVE 64%'), findsOneWidget);
    });
  });
}
