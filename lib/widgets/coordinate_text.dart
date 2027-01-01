import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/coordinate_format.dart';
import '../services/coordinate_format_prefs.dart';
import 'app_notification.dart';

/// Coordinates of a waypoint in the user's chosen format (decimal degrees,
/// DMS, UTM or MGRS). Tap copies them in that format; long-press switches
/// to the next format, which is saved and used everywhere.
class CoordinateText extends StatefulWidget {
  final double latitude;
  final double longitude;
  final TextStyle? style;
  final CoordinateFormatPrefs? prefs;

  const CoordinateText({
    super.key,
    required this.latitude,
    required this.longitude,
    this.style,
    this.prefs,
  });

  @override
  State<CoordinateText> createState() => _CoordinateTextState();
}

class _CoordinateTextState extends State<CoordinateText> {
  late final CoordinateFormatPrefs _prefs =
      widget.prefs ?? CoordinateFormatPrefs.instance;

  @override
  void initState() {
    super.initState();
    _prefs.load();
  }

  Future<void> _copy() async {
    final text = CoordinateFormatter.format(
      widget.latitude,
      widget.longitude,
      _prefs.format,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    AppNotification.success(context, 'Coordinates copied: $text');
  }

  Future<void> _cycle() async {
    await _prefs.cycle();
    if (!mounted) return;
    AppNotification.info(
      context,
      'Coordinates: ${_prefs.format.description}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _prefs,
      builder: (context, _) {
        final format = _prefs.format;
        final text = CoordinateFormatter.format(
          widget.latitude,
          widget.longitude,
          format,
        );
        return Semantics(
          button: true,
          label: 'Coordinates $text. Tap to copy, long-press to change format',
          child: InkWell(
            key: const ValueKey('waypoint-coordinates'),
            borderRadius: BorderRadius.circular(6),
            onTap: _copy,
            onLongPress: _cycle,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          widget.style ??
                          const TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ),
                  if (format != CoordinateFormat.decimal) ...[
                    const SizedBox(width: 6),
                    Text(
                      format.shortLabel,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  const Icon(Icons.copy_rounded, size: 12, color: Colors.white38),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
