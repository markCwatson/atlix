import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:url_launcher/url_launcher.dart';

import '../blocs/subscription_cubit.dart';

/// Shows the App Store compliant upgrade paywall bottom sheet.
///
/// Complies with App Store Review Guidelines 2.1(b) and 3.1.2:
/// - Clear loading & error states (no silent failures or dead buttons)
/// - Full subscription disclosures (title, price, 1-month auto-renew terms)
/// - Functional links to Terms of Use (EULA) and Privacy Policy
/// - Restore purchases action with feedback
Future<void> showUpgradeBottomSheet(BuildContext context) {
  final subCubit = context.read<SubscriptionCubit>();
  // If product wasn't loaded on initial start, attempt reload when opening sheet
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

class _UpgradeSheetContent extends StatelessWidget {
  const _UpgradeSheetContent();

  static const String _termsUrl =
      'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';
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
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('✓ Welcome to Atlix Pro! All features unlocked.'),
              backgroundColor: Colors.green,
            ),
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

        final product = state is SubscriptionFree
            ? state.product
            : (state is SubscriptionError ? state.product : null);
        final price = product?.price ?? '';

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
                  'Unlock track identification, plant identification, unlimited weapon profiles, and remove all ads.',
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

                // Primary Purchase Button or Unavailable Warning
                if (isLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: CircularProgressIndicator(
                      color: Colors.orangeAccent,
                    ),
                  )
                else if (product != null)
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
                            cubit.purchase();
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
                            price.isNotEmpty
                                ? 'Subscribe — $price / month'
                                : 'Subscribe to Pro',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  )
                else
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
                        const Text(
                          'Subscription details could not be retrieved from App Store. Check your internet connection or try again.',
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

                // Guideline 3.1.2 disclosures
                const Text(
                  'Atlix Pro Monthly • Auto-Renewable Subscription\n'
                  'Payment will be charged to your Apple ID account at confirmation of purchase. Subscription automatically renews monthly unless auto-renew is turned off at least 24 hours before the end of the current period. Your account will be charged for renewal within 24 hours prior to the end of the current period. You can manage or cancel your subscriptions in your App Store account settings at any time.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white38, fontSize: 10, height: 1.4),
                ),
                const SizedBox(height: 10),

                // Terms of Use (EULA) and Privacy Policy links
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    InkWell(
                      onTap: () => _launch(_termsUrl),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Text(
                          'Terms of Use (EULA)',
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
                        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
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
