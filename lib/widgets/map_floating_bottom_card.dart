import 'package:flutter/material.dart';

/// A full-width map card raised above the Tools and Map Controls buttons.
/// The bottom safe-area inset is removed because the card no longer reaches
/// the bottom edge.
class MapFloatingBottomCard extends StatelessWidget {
  const MapFloatingBottomCard({
    super.key,
    required this.maxHeight,
    required this.child,
  });

  final double maxHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
        child: MediaQuery.removePadding(
          context: context,
          removeBottom: true,
          child: child,
        ),
      ),
    );
  }
}

/// Scrolls a shot card's content when it is taller than the available space.
/// Sits inside the swipe-to-dismiss transform so dragging the card down does
/// not clip it. The scroll view accepts drags only when the content overflows.
class MapFloatingCardScroll extends StatelessWidget {
  const MapFloatingCardScroll({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SingleChildScrollView(
        primary: false,
        physics: const ClampingScrollPhysics(),
        child: child,
      ),
    );
  }
}
