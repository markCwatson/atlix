import 'package:flutter/material.dart';

import '../map_menu_layers.dart';

/// Colour of camping trip routes drawn on the main map.
const Color campingTripRouteColor = Color(0xFFE040FB);

/// Bottom card while a camping trip is shown on the main map: Back to the
/// trip, its name and contents (tap to re-fit), and X to clear it. Same
/// pattern as the shown saved hike card.
class ShownCampingTripCard extends StatelessWidget {
  final double bottom;
  final String name;
  final String summary;
  final VoidCallback onBack;
  final VoidCallback onFit;
  final VoidCallback onClose;

  const ShownCampingTripCard({
    super.key,
    required this.bottom,
    required this.name,
    required this.summary,
    required this.onBack,
    required this.onFit,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: bottom,
      left: 12,
      right: 12,
      child: MapMenuCard(stackOrder: MapCardOrder.detail, child: Center(heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Material(
            key: const ValueKey('shown-camping-card'),
            color: Colors.black87,
            elevation: 4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: campingTripRouteColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    TextButton.icon(
                      key: const ValueKey('shown-camping-back'),
                      onPressed: onBack,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.orangeAccent,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.arrow_back, size: 16),
                      label: const Text('Back', style: TextStyle(fontSize: 12)),
                    ),
                    Expanded(
                      child: InkWell(
                        key: const ValueKey('shown-camping-fit'),
                        onTap: onFit,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.cabin_outlined,
                                color: Colors.orangeAccent,
                                size: 15,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  name,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('shown-camping-close'),
                      tooltip: 'Close: remove camping trip from map',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 34,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: onClose,
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white70,
                        size: 18,
                      ),
                    ),
                  ],
                ),
                InkWell(
                  onTap: onFit,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        summary,
                        key: const ValueKey('shown-camping-summary'),
                        maxLines: 1,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      )),
    );
  }
}
