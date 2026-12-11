import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import 'package:atlix/services/paywall_copy.dart';
import 'package:atlix/services/store_offers.dart';
import 'package:atlix/widgets/upgrade_sheet.dart';

PricingPhaseWrapper _phase(
  String price,
  int micros,
  String period, {
  RecurrenceMode mode = RecurrenceMode.infiniteRecurring,
  int cycles = 0,
}) => PricingPhaseWrapper(
  billingCycleCount: cycles,
  billingPeriod: period,
  formattedPrice: price,
  priceAmountMicros: micros,
  priceCurrencyCode: 'CAD',
  recurrenceMode: mode,
);

SubscriptionOfferDetailsWrapper _offer(
  String token,
  List<PricingPhaseWrapper> phases, {
  String? offerId,
}) => SubscriptionOfferDetailsWrapper(
  basePlanId: 'base',
  offerId: offerId,
  offerTags: const [],
  offerIdToken: token,
  pricingPhases: phases,
);

/// All entries Play returns for one subscription (one per offer).
List<GooglePlayProductDetails> _entries(
  String id,
  List<SubscriptionOfferDetailsWrapper> offers,
) => GooglePlayProductDetails.fromProductDetails(
  ProductDetailsWrapper(
    description: 'd',
    name: 'Atlix Pro',
    productId: id,
    productType: ProductType.subs,
    subscriptionOfferDetails: offers,
    title: 'Atlix Pro',
  ),
);

final _base = _offer('base-token', [_phase('\$19.99', 19990000, 'P1Y')]);
final _trial = _offer('trial-token', [
  _phase('Free', 0, 'P1W', mode: RecurrenceMode.finiteRecurring, cycles: 1),
  _phase('\$19.99', 19990000, 'P1Y'),
], offerId: 'free-trial');

void main() {
  group('offer selection', () {
    test('picks the free-trial offer even when the base plan is first', () {
      final entries = _entries('atlix_pro_yearly', [_base, _trial]);
      final chosen = selectOffer(entries) as GooglePlayProductDetails;
      expect(chosen.offerToken, 'trial-token');
    });

    test('picks the trial offer when it is listed first too', () {
      final entries = _entries('atlix_pro_yearly', [_trial, _base]);
      final chosen = selectOffer(entries) as GooglePlayProductDetails;
      expect(chosen.offerToken, 'trial-token');
    });

    test('falls back to the base plan when there is no trial', () {
      final promo = _offer('promo', [
        _phase('\$9.99', 9990000, 'P1M', mode: RecurrenceMode.finiteRecurring),
        _phase('\$19.99', 19990000, 'P1Y'),
      ], offerId: 'promo');
      final entries = _entries('atlix_pro_yearly', [promo, _base]);
      final chosen = selectOffer(entries) as GooglePlayProductDetails;
      expect(chosen.offerToken, 'base-token');
    });

    test('a single entry is returned as is', () {
      final entries = _entries('atlix_pro_yearly', [_base]);
      expect(selectOffer(entries), same(entries.single));
    });
  });

  group('purchase params', () {
    test('Play purchases carry the chosen offer token', () {
      final entries = _entries('atlix_pro_yearly', [_base, _trial]);
      final param = buildPurchaseParam(selectOffer(entries));
      expect(param, isA<GooglePlayPurchaseParam>());
      expect((param as GooglePlayPurchaseParam).offerToken, 'trial-token');
    });
  });

  group('trial detection', () {
    test('Play trial offer reports a 1-week trial and the recurring price', () {
      final trial = _entries('atlix_pro_yearly', [_base, _trial])[1];
      final info = FreeTrialOfferInfo.fromProduct(trial);
      expect(info.hasFreeTrial, isTrue);
      expect(info.trialDuration, '1-week');
      expect(info.localizedPrice, '\$19.99');
    });

    test('Play base plan has no trial', () {
      final base = _entries('atlix_pro_yearly', [_base, _trial])[0];
      final info = FreeTrialOfferInfo.fromProduct(base);
      expect(info.hasFreeTrial, isFalse);
      expect(info.localizedPrice, '\$19.99');
    });

    test('a P7D trial is also labelled 1-week', () {
      final seven = _offer('t7', [
        _phase('Free', 0, 'P7D', mode: RecurrenceMode.finiteRecurring),
        _phase('\$2.99', 2990000, 'P1M'),
      ], offerId: 'free-trial');
      final p = _entries('atlix_pro_monthly', [seven]).single;
      expect(FreeTrialOfferInfo.fromProduct(p).trialDuration, '1-week');
      expect(recurringPriceOf(p), '\$2.99');
    });

    test('billing period labels', () {
      expect(trialLabelFromBillingPeriod('P1W'), '1-week');
      expect(trialLabelFromBillingPeriod('P7D'), '1-week');
      expect(trialLabelFromBillingPeriod('P2W'), '2-weeks');
      expect(trialLabelFromBillingPeriod('P3D'), '3-days');
      expect(trialLabelFromBillingPeriod('P1D'), '1-day');
      expect(trialLabelFromBillingPeriod('P1M'), '1-month');
      expect(trialLabelFromBillingPeriod('P1W3D'), '10-days');
      expect(trialLabelFromBillingPeriod('bogus'), isNull);
    });

    test('no product means no trial', () {
      expect(FreeTrialOfferInfo.fromProduct(null).hasFreeTrial, isFalse);
    });
  });

  group('platform text', () {
    test('iOS wording is unchanged', () {
      const c = PaywallCopy.ios;
      expect(
        c.disclosure(
          isYearly: true,
          yearlyPrice: '\$19.99',
          monthlyPrice: '\$2.99',
        ),
        'Atlix Pro Yearly • Auto-Renewable Subscription with Free Trial\n'
        'Start with a 1-week free trial. The subscription automatically renews at \$19.99 / year unless canceled at least 24 hours before the end of the trial period. Payment will be charged to your Apple ID account upon conclusion of the free trial. Your account will be charged for renewal within 24 hours prior to the end of each billing period. You can manage or cancel your subscriptions anytime in your App Store Account Settings.',
      );
      expect(
        c.disclosure(
          isYearly: false,
          yearlyPrice: '\$19.99',
          monthlyPrice: '\$2.99',
        ),
        'Atlix Pro Monthly • Auto-Renewable Subscription with Free Trial\n'
        'Start with a 1-week free trial. The subscription automatically renews at \$2.99 / month unless canceled at least 24 hours before the end of the trial period. Payment will be charged to your Apple ID account upon conclusion of the free trial. Your account will be charged for renewal within 24 hours prior to the end of each billing period. You can manage or cancel your subscriptions anytime in your App Store Account Settings.',
      );
      expect(
        c.termsUrl,
        'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/',
      );
      expect(c.termsLabel, 'Terms of Use (EULA)');
      expect(
        c.serviceUnavailable,
        'App Store is currently unavailable. Please check your network connection.',
      );
      expect(
        c.productNotLoaded,
        'Subscription product could not be loaded from the App Store. Please try again.',
      );
      expect(
        c.detailsUnavailable,
        'Subscription details could not be retrieved from App Store. Check your internet connection or try again.',
      );
    });

    test('Android wording refers to Google Play, not Apple', () {
      const c = PaywallCopy.android;
      final text = c.disclosure(
        isYearly: true,
        yearlyPrice: '\$19.99',
        monthlyPrice: '\$2.99',
      );
      expect(text, contains('Google Play account'));
      expect(text, contains('Play Store'));
      for (final s in [
        text,
        c.termsUrl,
        c.serviceUnavailable,
        c.productNotLoaded,
        c.detailsUnavailable,
      ]) {
        expect(s.toLowerCase(), isNot(contains('apple')));
        expect(s, isNot(contains('App Store')));
      }
      expect(
        c.serviceUnavailable,
        startsWith('Google Play is currently unavailable'),
      );
      expect(c.termsUrl, startsWith('https://play.google.com/'));
    });

    test('forPlatform picks by platform', () {
      expect(
        PaywallCopy.forPlatform(isAndroid: true),
        same(PaywallCopy.android),
      );
      expect(PaywallCopy.forPlatform(isAndroid: false), same(PaywallCopy.ios));
    });
  });
}
