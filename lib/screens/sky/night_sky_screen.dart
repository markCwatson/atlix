import 'package:flutter/material.dart';

import '../../widgets/sky/tonights_sky_card.dart';
import 'star_finder_screen.dart';

/// Standalone Night Sky screen launched from the left Tools menu ("Night Sky").
class NightSkyScreen extends StatelessWidget {
  final double lat;
  final double lon;
  final String? locationLabel;
  final DateTime? date;

  const NightSkyScreen({
    super.key,
    required this.lat,
    required this.lon,
    this.locationLabel,
    this.date,
  });

  @override
  Widget build(BuildContext context) {
    final targetDate = date ?? DateTime.now();
    return Scaffold(
      backgroundColor: const Color(0xFF0A0D14),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0D14),
        foregroundColor: Colors.white,
        title: const Text('Night Sky'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (locationLabel != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '$locationLabel (${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)})',
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
            ),
          TonightsSkyCard(
            lat: lat,
            lon: lon,
            date: targetDate,
            onOpenStarFinder: () => _openStarFinder(context),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              key: const Key('launch-star-finder-cta'),
              onPressed: () => _openStarFinder(context),
              icon: const Icon(Icons.auto_awesome),
              label: const Text('Open Point-at-the-Sky Star Finder'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amberAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
                textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openStarFinder(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StarFinderScreen(lat: lat, lon: lon),
      ),
    );
  }
}
