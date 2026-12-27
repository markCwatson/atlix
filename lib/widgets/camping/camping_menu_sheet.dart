import 'package:flutter/material.dart';

import '../../models/campsite.dart';
import '../toolbar_sheets.dart';

/// Bottom sheet opened from the left Tools menu's Camping button.
/// Styled to match [HikeMenuSheet] and [LayersMenuSheet].
class CampingMenuSheet extends StatelessWidget {
  final bool isPro;
  final bool layerEnabled;
  final int visibleSiteCount;
  final int downloadedAreaCount;
  final CampsiteFilter filter;
  final VoidCallback onToggleLayer;
  final VoidCallback onDownloadArea;
  final VoidCallback onFilters;
  final VoidCallback onNearestCamps;
  final VoidCallback onMyCamps;
  final VoidCallback onCampingTrips;
  final VoidCallback onUpgrade;

  const CampingMenuSheet({
    super.key,
    required this.isPro,
    required this.layerEnabled,
    required this.visibleSiteCount,
    required this.downloadedAreaCount,
    required this.filter,
    required this.onToggleLayer,
    required this.onDownloadArea,
    required this.onFilters,
    required this.onNearestCamps,
    required this.onMyCamps,
    required this.onCampingTrips,
    required this.onUpgrade,
  });

  @override
  Widget build(BuildContext context) {
    final locked = !isPro;
    final layerSubtitle = layerEnabled
        ? (visibleSiteCount > 0
              ? 'Showing $visibleSiteCount campsites on map'
              : 'Campsites layer active')
        : 'Parks Canada, Recreation.gov, BLM & USFS';
    final downloadSubtitle = downloadedAreaCount > 0
        ? '$downloadedAreaCount offline area${downloadedAreaCount == 1 ? '' : 's'} saved'
        : 'Save campsites in this map view for offline use';

    return ToolbarSheetScaffold(
      title: 'Camping',
      children: [
        ToolbarSheetOption(
          key: const Key('camping-option-layer'),
          icon: Icons.cabin,
          color: Colors.greenAccent,
          label: 'Campsites Layer',
          subtitle: layerSubtitle,
          active: layerEnabled,
          locked: locked,
          onTap: locked ? onUpgrade : onToggleLayer,
        ),
        ToolbarSheetOption(
          key: const Key('camping-option-download'),
          icon: Icons.download_for_offline_outlined,
          color: Colors.lightBlueAccent,
          label: 'Download Area (Offline)',
          subtitle: downloadSubtitle,
          locked: locked,
          onTap: locked ? onUpgrade : onDownloadArea,
        ),
        ToolbarSheetOption(
          key: const Key('camping-option-filters'),
          icon: Icons.tune,
          color: Colors.amberAccent,
          label: 'Filters',
          subtitle: filter.summary(),
          active: filter.isActive,
          locked: locked,
          onTap: locked ? onUpgrade : onFilters,
        ),
        ToolbarSheetOption(
          key: const Key('camping-option-nearest'),
          icon: Icons.near_me_outlined,
          color: Colors.tealAccent,
          label: 'Nearest Camps',
          subtitle: 'Sorted by distance • works offline',
          locked: locked,
          onTap: locked ? onUpgrade : onNearestCamps,
        ),
        ToolbarSheetOption(
          key: const Key('camping-option-my-camps'),
          icon: Icons.push_pin_outlined,
          color: Colors.cyanAccent,
          label: 'My Camps',
          subtitle: 'Private camp pins with notes, rating & photo',
          locked: locked,
          onTap: locked ? onUpgrade : onMyCamps,
        ),
        ToolbarSheetOption(
          key: const Key('camping-option-trips'),
          icon: Icons.map_outlined,
          color: Colors.orangeAccent,
          label: 'Camping Trips',
          subtitle: 'Multi-night camps, drive times, weather & packing list',
          locked: locked,
          onTap: locked ? onUpgrade : onCampingTrips,
        ),
        const SizedBox(height: 6),
        Container(
          key: const Key('camping-disclaimer-banner'),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white12),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 16, color: Colors.white54),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  kCampingDisclaimer,
                  style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.35),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
