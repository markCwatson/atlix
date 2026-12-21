import 'package:in_app_purchase/in_app_purchase.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

/// Google Play returns one [GooglePlayProductDetails] per *offer* of a
/// subscription (base plan, plus each trial/promo offer), all sharing the same
/// product ID. These helpers pick the right entry explicitly and read the
/// trial and recurring price from the offer's pricing phases.

/// The Play offer a [GooglePlayProductDetails] entry stands for, or null.
SubscriptionOfferDetailsWrapper? playOfferOf(ProductDetails product) {
  if (product is! GooglePlayProductDetails) return null;
  final index = product.subscriptionIndex;
  final offers = product.productDetails.subscriptionOfferDetails;
  if (index == null || offers == null || index >= offers.length) return null;
  return offers[index];
}

/// The free (price 0) pricing phase of a Play offer, if it has one.
PricingPhaseWrapper? freeTrialPhaseOf(SubscriptionOfferDetailsWrapper offer) {
  for (final phase in offer.pricingPhases) {
    if (phase.priceAmountMicros == 0) return phase;
  }
  return null;
}

/// Free-trial phase of a Play product entry, or null (also null on iOS).
PricingPhaseWrapper? playFreeTrialPhase(ProductDetails product) {
  final offer = playOfferOf(product);
  return offer == null ? null : freeTrialPhaseOf(offer);
}

/// Formatted recurring price of a product: the last pricing phase of a Play
/// offer (the first phase of a trial offer is "Free"). Other stores: [price].
String recurringPriceOf(ProductDetails product) {
  final offer = playOfferOf(product);
  if (offer == null || offer.pricingPhases.isEmpty) return product.price;
  return offer.pricingPhases.last.formattedPrice;
}

/// Picks the entry to show and buy among the entries Play returned for one
/// product ID: an offer with a free-trial phase if there is one, otherwise the
/// base plan (an offer without an offer ID), otherwise the first entry.
/// Anything that isn't Google Play is returned unchanged (first entry).
ProductDetails selectOffer(List<ProductDetails> candidates) {
  assert(candidates.isNotEmpty);
  if (candidates.length == 1 || candidates.first is! GooglePlayProductDetails) {
    return candidates.first;
  }
  for (final c in candidates) {
    if (playFreeTrialPhase(c) != null) return c;
  }
  for (final c in candidates) {
    if (playOfferOf(c)?.offerId == null) return c;
  }
  return candidates.first;
}

/// Purchase parameters; on Play the chosen offer's token is passed explicitly.
PurchaseParam buildPurchaseParam(ProductDetails product) {
  if (product is GooglePlayProductDetails) {
    return GooglePlayPurchaseParam(
      productDetails: product,
      offerToken: product.offerToken,
    );
  }
  return PurchaseParam(productDetails: product);
}

/// Turns an ISO-8601 billing period (P7D, P1W, P1M, P1Y, P2W3D ...) into the
/// same label style the iOS paywall uses ("1-week", "3-days", "2-months").
String? trialLabelFromBillingPeriod(String period) {
  final m = RegExp(
    r'^P(?:(\d+)Y)?(?:(\d+)M)?(?:(\d+)W)?(?:(\d+)D)?$',
  ).firstMatch(period);
  if (m == null) return null;
  final years = int.tryParse(m.group(1) ?? '') ?? 0;
  final months = int.tryParse(m.group(2) ?? '') ?? 0;
  final weeks = int.tryParse(m.group(3) ?? '') ?? 0;
  final days = int.tryParse(m.group(4) ?? '') ?? 0;
  final parts = [years, months, weeks, days].where((v) => v > 0).length;
  if (parts == 0) return null;

  String label(int count, String unit) =>
      count == 1 ? '1-$unit' : '$count-${unit}s';

  if (parts > 1) {
    // Mixed units (e.g. P1W3D): express as days.
    final total = years * 365 + months * 30 + weeks * 7 + days;
    return total == 7 ? '1-week' : label(total, 'day');
  }
  if (years > 0) return label(years, 'year');
  if (months > 0) return label(months, 'month');
  if (weeks > 0) return label(weeks, 'week');
  return days == 7 ? '1-week' : label(days, 'day');
}

/// Offline fallback prices, used until the store products load. Keep these in
/// sync with the prices configured in App Store Connect / Google Play Console.
const String kFallbackYearlyPrice = '\$12.99';
const String kFallbackMonthlyPrice = '\$2.99';

/// Savings of the yearly plan against 12 months of the monthly plan, shown
/// when the store products (or their prices) aren't available: $12.99/yr vs
/// $2.99/mo x 12 = $35.88/yr.
const int kFallbackYearlySavingsPercent = 64;

/// Recurring raw price of a product. On Google Play the product's [rawPrice]
/// is the *first* pricing phase, which is 0 ("Free") for a free-trial offer,
/// so read the last (recurring) phase there, matching [recurringPriceOf].
double recurringRawPriceOf(ProductDetails product) {
  final offer = playOfferOf(product);
  if (offer == null || offer.pricingPhases.isEmpty) return product.rawPrice;
  return offer.pricingPhases.last.priceAmountMicros / 1000000.0;
}

/// Percentage saved by paying [yearlyRaw] once a year instead of
/// [monthlyRaw] every month, rounded to a whole percent. Returns
/// [kFallbackYearlySavingsPercent] when either price is missing, or when the
/// yearly plan isn't actually cheaper.
int yearlySavingsPercent({double? monthlyRaw, double? yearlyRaw}) {
  if (monthlyRaw == null || yearlyRaw == null) {
    return kFallbackYearlySavingsPercent;
  }
  final monthlyYear = monthlyRaw * 12;
  if (monthlyRaw > 0 && yearlyRaw > 0 && yearlyRaw < monthlyYear) {
    return ((1 - yearlyRaw / monthlyYear) * 100).round();
  }
  return kFallbackYearlySavingsPercent;
}

/// [yearlySavingsPercent] computed from the live store products.
int yearlySavingsPercentForProducts({
  ProductDetails? monthlyProduct,
  ProductDetails? yearlyProduct,
}) => yearlySavingsPercent(
  monthlyRaw: monthlyProduct == null
      ? null
      : recurringRawPriceOf(monthlyProduct),
  yearlyRaw: yearlyProduct == null ? null : recurringRawPriceOf(yearlyProduct),
);

/// Per-month cost of the yearly plan (e.g. "$1.08"), formatted like the
/// product's own localized recurring price. Falls back to the USD offline
/// value when the yearly product isn't loaded or its price is unknown.
String yearlyPerMonthPriceOf(ProductDetails? yearlyProduct) {
  const fallback = '\$1.08';
  if (yearlyProduct == null) return fallback;
  final raw = recurringRawPriceOf(yearlyProduct);
  if (raw <= 0) return fallback;
  final localized = recurringPriceOf(yearlyProduct);
  final amount = (raw / 12).toStringAsFixed(2);
  // Keep the localized number format (e.g. "12,99" -> comma decimals).
  final decimalComma = RegExp(r'\d,\d{2}(?!\d)').hasMatch(localized);
  final shown = decimalComma ? amount.replaceAll('.', ',') : amount;
  final m = RegExp(r'^(\D*)[\d.,\u00a0\s]*\d(\D*)$').firstMatch(localized);
  if (m == null) return '${yearlyProduct.currencySymbol}$shown';
  return '${m.group(1)}$shown${m.group(2)}';
}
