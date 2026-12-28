import 'package:flutter/material.dart';

import '../services/gps_hud_prefs.dart';
import '../services/low_power_prefs.dart';
import 'gps_hud.dart';
import 'weather/wind_pill.dart';

const Key kLowPowerIndicatorKey = Key('low-power-indicator');

/// Diameter (pt) of the round Low Power Mode indicator.
const double kLowPowerIndicatorSize = 30;

/// Gap (pt) between the GPS panel (or the compass) and the indicator.
const double kLowPowerIndicatorGap = 6;

/// Width (pt) the indicator takes beside the GPS panel.
const double kLowPowerIndicatorBand =
    kLowPowerIndicatorSize + kLowPowerIndicatorGap;

/// Left edge of the indicator: just right of the GPS panel, or just right
/// of the compass when the GPS panel is hidden.
double lowPowerIndicatorLeft(
  Size size,
  EdgeInsets padding, {
  required bool gpsHudVisible,
  double reserveRight = 0,
}) {
  final hudLeft = gpsHudLeft(padding);
  if (!gpsHudVisible) return hudLeft;
  return hudLeft +
      gpsHudWidth(size, padding, reserveRight: reserveRight) +
      kLowPowerIndicatorGap;
}

/// Small leaf badge shown on the map while Low Power Mode is on, just to
/// the right of the GPS panel (or of the compass when the panel is hidden).
/// Tapping it explains what the mode does.
class LowPowerMapIndicator extends StatelessWidget {
  const LowPowerMapIndicator({
    super.key,
    required this.left,
    required this.top,
    this.onTap,
  });

  final double left;
  final double top;
  final VoidCallback? onTap;

  static const Color _green = Color(0xFF4ADE80);

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left,
      top: top,
      child: Semantics(
        button: true,
        label: 'Low Power Mode on',
        child: Tooltip(
          message: 'Low Power Mode is on',
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: kLowPowerIndicatorKey,
              customBorder: const CircleBorder(),
              onTap: onTap ?? () => showLowPowerInfoDialog(context),
              child: Container(
                width: kLowPowerIndicatorSize,
                height: kLowPowerIndicatorSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xE60B141A), Color(0xD9090F14)],
                  ),
                  border: Border.all(
                    color: _green.withValues(alpha: 0.6),
                    width: 1,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x66000000),
                      blurRadius: 10,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(Icons.eco, size: 17, color: _green),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Positions [LowPowerMapIndicator] from the saved GPS panel visibility and
/// Low Power Mode, rebuilding when either changes.
class LowPowerMapIndicatorSlot extends StatefulWidget {
  const LowPowerMapIndicatorSlot({super.key, this.onOpenSettings});

  /// Opens Settings (used by the info dialog's "Settings" button).
  final VoidCallback? onOpenSettings;

  @override
  State<LowPowerMapIndicatorSlot> createState() =>
      _LowPowerMapIndicatorSlotState();
}

class _LowPowerMapIndicatorSlotState extends State<LowPowerMapIndicatorSlot> {
  @override
  void initState() {
    super.initState();
    GpsHudPrefs.instance.load();
    LowPowerPrefs.instance.load();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        GpsHudPrefs.instance,
        LowPowerPrefs.instance,
      ]),
      builder: (context, _) {
        if (!LowPowerPrefs.instance.enabled) return const SizedBox.shrink();
        final mq = MediaQuery.of(context);
        return LowPowerMapIndicator(
          left: lowPowerIndicatorLeft(
            mq.size,
            mq.padding,
            gpsHudVisible: GpsHudPrefs.instance.visible,
            reserveRight: kLowPowerIndicatorBand,
          ),
          top:
              gpsHudTop(mq.padding) +
              (kMapCompassSize - kLowPowerIndicatorSize) / 2,
          onTap: () => showLowPowerInfoDialog(
            context,
            onOpenSettings: widget.onOpenSettings,
          ),
        );
      },
    );
  }
}

/// Short explanation shown when the map indicator is tapped.
Future<void> showLowPowerInfoDialog(
  BuildContext context, {
  VoidCallback? onOpenSettings,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('low-power-info-dialog'),
      backgroundColor: Colors.grey[850],
      title: const Text(
        'Low Power Mode is on',
        style: TextStyle(color: Colors.white),
      ),
      content: const Text(
        'Atlix is saving battery: GPS updates less often, the compass and '
        'GPS panel refresh more slowly, and the wind animation runs at a '
        'lower frame rate. Hike distance and calories are slightly less '
        'precise.\n\nTurn it off in Settings.',
        style: TextStyle(color: Colors.white70),
      ),
      actions: [
        if (onOpenSettings != null)
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              onOpenSettings();
            },
            child: const Text('Settings'),
          ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
