import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
// ignore: depend_on_referenced_packages
import 'package:in_app_purchase_storekit/store_kit_wrappers.dart';
import 'package:url_launcher/url_launcher.dart';

import '../blocs/subscription_cubit.dart';
import '../services/paywall_copy.dart';
import '../services/store_offers.dart';
import '../services/subscription_service.dart';
import 'app_notification.dart';

/// Free trial / introductory offer details parsed from StoreKit product details.
class FreeTrialOfferInfo {
  final bool hasFreeTrial;
  final String trialDuration; // e.g. "1-week"
  final String localizedPrice;

  const FreeTrialOfferInfo({
    required this.hasFreeTrial,
    required this.trialDuration,
    required this.localizedPrice,
  });

  factory FreeTrialOfferInfo.fromProduct(ProductDetails? product) {
    if (product == null) {
      return const FreeTrialOfferInfo(
        hasFreeTrial: false,
        trialDuration: '',
        localizedPrice: '',
      );
    }

    final price = recurringPriceOf(product);

    // 0. Google Play: a free (price 0) pricing phase in the selected offer.
    if (product is GooglePlayProductDetails) {
      final phase = playFreeTrialPhase(product);
      final label = phase == null
          ? null
          : trialLabelFromBillingPeriod(phase.billingPeriod);
      if (label != null) {
        return FreeTrialOfferInfo(
          hasFreeTrial: true,
          trialDuration: label,
          localizedPrice: price,
        );
      }
    }

    // 1. StoreKit 1 wrapper (AppStoreProductDetails)
    if (product is AppStoreProductDetails) {
      final intro = product.skProduct.introductoryPrice;
      if (intro != null &&
          intro.paymentMode == SKProductDiscountPaymentMode.freeTrail) {
        final count = intro.subscriptionPeriod.numberOfUnits;
        final unit = intro.subscriptionPeriod.unit;
        String unitStr;
        switch (unit) {
          case SKSubscriptionPeriodUnit.day:
            unitStr = count == 1 ? 'day' : 'days';
            break;
          case SKSubscriptionPeriodUnit.week:
            unitStr = count == 1 ? 'week' : 'weeks';
            break;
          case SKSubscriptionPeriodUnit.month:
            unitStr = count == 1 ? 'month' : 'months';
            break;
          case SKSubscriptionPeriodUnit.year:
            unitStr = count == 1 ? 'year' : 'years';
            break;
        }

        String trialLabel;
        if (unit == SKSubscriptionPeriodUnit.day && count == 7) {
          trialLabel = '1-week';
        } else {
          trialLabel = count == 1 ? '1-$unitStr' : '$count-$unitStr';
        }

        return FreeTrialOfferInfo(
          hasFreeTrial: true,
          trialDuration: trialLabel,
          localizedPrice: price,
        );
      }
    }

    // 2. StoreKit 2 wrapper (AppStoreProduct2Details)
    if (product is AppStoreProduct2Details) {
      final offers = product.sk2Product.subscription?.promotionalOffers ?? [];
      for (final offer in offers) {
        if (offer.type == SK2SubscriptionOfferType.introductory &&
            offer.paymentMode == SK2SubscriptionOfferPaymentMode.freeTrial) {
          final count = offer.period.value;
          final unit = offer.period.unit;
          String unitStr;
          switch (unit) {
            case SK2SubscriptionPeriodUnit.day:
              unitStr = count == 1 ? 'day' : 'days';
              break;
            case SK2SubscriptionPeriodUnit.week:
              unitStr = count == 1 ? 'week' : 'weeks';
              break;
            case SK2SubscriptionPeriodUnit.month:
              unitStr = count == 1 ? 'month' : 'months';
              break;
            case SK2SubscriptionPeriodUnit.year:
              unitStr = count == 1 ? 'year' : 'years';
              break;
          }

          String trialLabel;
          if (unit == SK2SubscriptionPeriodUnit.day && count == 7) {
            trialLabel = '1-week';
          } else {
            trialLabel = count == 1 ? '1-$unitStr' : '$count-$unitStr';
          }

          return FreeTrialOfferInfo(
            hasFreeTrial: true,
            trialDuration: trialLabel,
            localizedPrice: price,
          );
        }
      }
    }

    return FreeTrialOfferInfo(
      hasFreeTrial: false,
      trialDuration: '',
      localizedPrice: price,
    );
  }
}

/// Shows the App Store compliant upgrade paywall bottom sheet.
Future<void> showUpgradeBottomSheet(BuildContext context) {
  final subCubit = context.read<SubscriptionCubit>();
  if (subCubit.state is SubscriptionFree) {
    final freeState = subCubit.state as SubscriptionFree;
    if (freeState.product == null) {
      subCubit.reload();
    }
  }

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.grey[900],
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return BlocProvider.value(
        value: subCubit,
        child: const _UpgradeSheetContent(),
      );
    },
  );
}

class _UpgradeSheetContent extends StatefulWidget {
  const _UpgradeSheetContent();

  @override
  State<_UpgradeSheetContent> createState() => _UpgradeSheetContentState();
}

class _UpgradeSheetContentState extends State<_UpgradeSheetContent> {
  // Yearly plan selected by default per user request
  String _selectedProductId = kProYearlySubscriptionId;

  final PaywallCopy _copy = PaywallCopy.current;
  static const String _privacyUrl =
      'https://markcwatson.dev/atlix/privacy.html';

  Future<void> _launch(String urlString) async {
    final uri = Uri.parse(urlString);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<SubscriptionCubit, SubscriptionState>(
      listener: (context, state) {
        if (state is SubscriptionPro) {
          AppNotification.success(
            context,
            'All features are unlocked.',
            title: 'Welcome to Atlix Pro',
          );
          Navigator.of(context, rootNavigator: true).pop();
        } else if (state is SubscriptionError) {
          showDialog<void>(
            context: context,
            builder: (dCtx) => AlertDialog(
              backgroundColor: Colors.grey[900],
              title: const Text(
                'Subscription Notice',
                style: TextStyle(color: Colors.white),
              ),
              content: Text(
                state.message.replaceFirst('StateError: ', ''),
                style: const TextStyle(color: Colors.white70),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(dCtx);
                    context.read<SubscriptionCubit>().reload();
                  },
                  child: const Text(
                    'Retry',
                    style: TextStyle(color: Colors.orangeAccent),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text(
                    'OK',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              ],
            ),
          );
        }
      },
      builder: (context, state) {
        final cubit = context.read<SubscriptionCubit>();
        final isPurchasing = state is SubscriptionPurchasing;
        final isLoading = state is SubscriptionLoading;

        // Retrieve products from state
        ProductDetails? yearlyProduct;
        ProductDetails? monthlyProduct;
        ProductDetails? fallbackProduct;

        if (state is SubscriptionFree) {
          yearlyProduct = state.yearlyProduct;
          monthlyProduct = state.monthlyProduct;
          fallbackProduct = state.product;
        } else if (state is SubscriptionError) {
          yearlyProduct = state.yearlyProduct;
          monthlyProduct = state.monthlyProduct;
          fallbackProduct = state.product;
        }

        // Determine currently active selected product
        final isYearlySelected = _selectedProductId == kProYearlySubscriptionId;
        final selectedProduct =
            (isYearlySelected ? yearlyProduct : monthlyProduct) ??
            fallbackProduct;

        final hasAnyProduct =
            yearlyProduct != null ||
            monthlyProduct != null ||
            fallbackProduct != null;

        final trialInfo = FreeTrialOfferInfo.fromProduct(selectedProduct);
        final yearlyPrice =
            (yearlyProduct == null ? null : recurringPriceOf(yearlyProduct)) ??
            kFallbackYearlyPrice;
        final monthlyPrice =
            (monthlyProduct == null
                ? null
                : recurringPriceOf(monthlyProduct)) ??
            kFallbackMonthlyPrice;
        final yearlySavings = yearlySavingsPercentForProducts(
          monthlyProduct: monthlyProduct,
          yearlyProduct: yearlyProduct,
        );

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Top drag handle
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),

                const Icon(Icons.star, color: Colors.orangeAccent, size: 48),
                const SizedBox(height: 12),
                const Text(
                  'Upgrade to Atlix Pro',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Unlock track identification, plant identification, unlimited weapon profiles, offline maps, and remove all ads.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: 20),

                // Features list
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    children: const [
                      _FeatureRow(
                        icon: Icons.pets,
                        text: 'Animal Track & Scat ID (YOLOv11)',
                      ),
                      SizedBox(height: 8),
                      _FeatureRow(
                        icon: Icons.local_florist,
                        text: 'Plant & Shrub Species Classifier',
                      ),
                      SizedBox(height: 8),
                      _FeatureRow(
                        icon: Icons.map,
                        text: 'High-Resolution Offline Map Downloads',
                      ),
                      SizedBox(height: 8),
                      _FeatureRow(
                        icon: Icons.tune,
                        text: 'Unlimited Rifle & Shotgun Profiles',
                      ),
                      SizedBox(height: 8),
                      _FeatureRow(
                        icon: Icons.block,
                        text: 'Completely Ad-Free Experience',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Subscription Plan Selector (Yearly vs Monthly)
                if (hasAnyProduct) ...[
                  // 1. Annual Plan (Selected by default, savings badge)
                  _PlanCard(
                    title: 'Annual Plan',
                    priceText: '$yearlyPrice / year',
                    subText:
                        '1-week free trial included  •  ${yearlyPerMonthPriceOf(yearlyProduct)}/mo',
                    badge: 'SAVE $yearlySavings%',
                    badgeColor: Colors.teal,
                    isSelected: isYearlySelected,
                    onTap: isPurchasing
                        ? null
                        : () => setState(() {
                            _selectedProductId = kProYearlySubscriptionId;
                          }),
                  ),
                  const SizedBox(height: 10),

                  // 2. Monthly Plan
                  _PlanCard(
                    title: 'Monthly Plan',
                    priceText: '$monthlyPrice / month',
                    subText: '1-week free trial included  •  Billed monthly',
                    badge: null,
                    isSelected: !isYearlySelected,
                    onTap: isPurchasing
                        ? null
                        : () => setState(() {
                            _selectedProductId = kProMonthlySubscriptionId;
                          }),
                  ),
                  const SizedBox(height: 18),
                ],

                // Primary Purchase Button or Unavailable Warning
                if (isLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: CircularProgressIndicator(
                      color: Colors.orangeAccent,
                    ),
                  )
                else if (hasAnyProduct) ...[
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orangeAccent,
                      foregroundColor: Colors.black,
                      minimumSize: const Size(double.infinity, 50),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: isPurchasing
                        ? null
                        : () {
                            cubit.purchase(productId: _selectedProductId);
                          },
                    child: isPurchasing
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              color: Colors.black,
                              strokeWidth: 2,
                            ),
                          )
                        : Text(
                            trialInfo.hasFreeTrial
                                ? 'Start ${trialInfo.trialDuration} Free Trial'
                                : (isYearlySelected
                                      ? 'Subscribe — $yearlyPrice / year'
                                      : 'Subscribe — $monthlyPrice / month'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    trialInfo.hasFreeTrial
                        ? '${trialInfo.trialDuration.replaceAll('-', ' ')} free, then ${isYearlySelected ? "$yearlyPrice / year" : "$monthlyPrice / month"}'
                        : (isYearlySelected
                              ? '$yearlyPrice per year (Save $yearlySavings%)'
                              : '$monthlyPrice per month'),
                    style: const TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ] else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.orange.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Colors.orangeAccent.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      children: [
                        const Text(
                          'Store Product Unavailable',
                          style: TextStyle(
                            color: Colors.orangeAccent,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _copy.detailsUnavailable,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.orangeAccent,
                            side: const BorderSide(color: Colors.orangeAccent),
                          ),
                          onPressed: () => cubit.reload(),
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Retry Loading Products'),
                        ),
                      ],
                    ),
                  ),

                const SizedBox(height: 8),

                // Restore Purchase button
                TextButton(
                  onPressed: isPurchasing ? null : () => cubit.restore(),
                  child: const Text(
                    'Restore Purchases',
                    style: TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                ),

                const SizedBox(height: 12),
                const Divider(color: Colors.white12),
                const SizedBox(height: 8),

                // Guideline 3.1.2 disclosures dynamically adapted to selection
                Text(
                  _copy.disclosure(
                    isYearly: isYearlySelected,
                    yearlyPrice: yearlyPrice,
                    monthlyPrice: monthlyPrice,
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white38,
                    fontSize: 10,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),

                // Terms of Use (EULA) and Privacy Policy links
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    InkWell(
                      onTap: () => _launch(_copy.termsUrl),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          _copy.termsLabel,
                          style: TextStyle(
                            color: Colors.orangeAccent,
                            fontSize: 11,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ),
                    const Text(' • ', style: TextStyle(color: Colors.white38)),
                    InkWell(
                      onTap: () => _launch(_privacyUrl),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          'Privacy Policy',
                          style: TextStyle(
                            color: Colors.orangeAccent,
                            fontSize: 11,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PlanCard extends StatelessWidget {
  final String title;
  final String priceText;
  final String subText;
  final String? badge;
  final Color? badgeColor;
  final bool isSelected;
  final VoidCallback? onTap;

  const _PlanCard({
    required this.title,
    required this.priceText,
    required this.subText,
    this.badge,
    this.badgeColor,
    required this.isSelected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? Colors.orange.withValues(alpha: 0.15)
              : Colors.grey[850],
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? Colors.orangeAccent : Colors.white12,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: isSelected ? Colors.orangeAccent : Colors.white38,
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.w500,
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: badgeColor ?? Colors.teal,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badge!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subText,
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ],
              ),
            ),
            Text(
              priceText,
              style: TextStyle(
                color: isSelected ? Colors.orangeAccent : Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _FeatureRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: Colors.orangeAccent, size: 18),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ],
    );
  }
}
