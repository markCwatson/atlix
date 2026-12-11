import 'dart:io' show Platform;

/// Store-specific paywall wording. The iOS strings are the shipped App Store
/// text and must not change; the Android strings are the Google Play
/// equivalents (Apple ID / App Store -> Google Play account / Google Play).
class PaywallCopy {
  const PaywallCopy._({
    required this.isAndroid,
    required this.storeName,
    required this.termsUrl,
    required this.termsLabel,
    required this.serviceUnavailable,
    required this.productNotLoaded,
    required this.detailsUnavailable,
    required this.chargeAccount,
    required this.manageText,
  });

  static const ios = PaywallCopy._(
    isAndroid: false,
    storeName: 'App Store',
    termsUrl:
        'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/',
    termsLabel: 'Terms of Use (EULA)',
    serviceUnavailable:
        'App Store is currently unavailable. Please check your network connection.',
    productNotLoaded:
        'Subscription product could not be loaded from the App Store. Please try again.',
    detailsUnavailable:
        'Subscription details could not be retrieved from App Store. Check your internet connection or try again.',
    chargeAccount: 'your Apple ID account',
    manageText: 'in your App Store Account Settings',
  );

  static const android = PaywallCopy._(
    isAndroid: true,
    storeName: 'Google Play',
    termsUrl: 'https://play.google.com/about/play-terms/',
    termsLabel: 'Terms of Service',
    serviceUnavailable:
        'Google Play is currently unavailable. Please check your network connection.',
    productNotLoaded:
        'Subscription product could not be loaded from Google Play. Please try again.',
    detailsUnavailable:
        'Subscription details could not be retrieved from Google Play. Check your internet connection or try again.',
    chargeAccount: 'your Google Play account',
    manageText:
        'in Google Play (Play Store > Payments & subscriptions > Subscriptions)',
  );

  static PaywallCopy forPlatform({required bool isAndroid}) =>
      isAndroid ? android : ios;

  static PaywallCopy get current => forPlatform(isAndroid: Platform.isAndroid);

  final bool isAndroid;
  final String storeName;
  final String termsUrl;
  final String termsLabel;
  final String serviceUnavailable;
  final String productNotLoaded;
  final String detailsUnavailable;
  final String chargeAccount;
  final String manageText;

  /// Auto-renewal disclosure shown under the subscribe button.
  String disclosure({
    required bool isYearly,
    required String yearlyPrice,
    required String monthlyPrice,
  }) {
    final plan = isYearly ? 'Yearly' : 'Monthly';
    final price = isYearly ? '$yearlyPrice / year' : '$monthlyPrice / month';
    return 'Atlix Pro $plan • Auto-Renewable Subscription with Free Trial\n'
        'Start with a 1-week free trial. The subscription automatically renews at $price unless canceled at least 24 hours before the end of the trial period. Payment will be charged to $chargeAccount upon conclusion of the free trial. Your account will be charged for renewal within 24 hours prior to the end of each billing period. You can manage or cancel your subscriptions anytime $manageText.';
  }
}
