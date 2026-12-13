import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../models/waypoint_colors.dart';
import '../../models/waypoint_types.dart';

/// Atlix accent used for waypoint pins and the Add Waypoint sheet.
const Color kWaypointAccent = WaypointColors.defaultColor;

/// A rendered map pin, PNG encoded, at [pixelRatio]x.
class WaypointPinImage {
  final int width;
  final int height;
  final double pixelRatio;
  final Uint8List png;

  const WaypointPinImage({
    required this.width,
    required this.height,
    required this.pixelRatio,
    required this.png,
  });
}

/// Draws the accent teardrop pin with the type's white glyph.
///
/// Pins are rendered at 3x so they stay crisp on 2x and 3x screens; register
/// them with the Mapbox style using [WaypointPinImage.pixelRatio] as the scale.
class WaypointPinRenderer {
  WaypointPinRenderer._();

  /// Logical size of the pin (points), including shadow padding.
  static const double logicalWidth = 48;
  static const double logicalHeight = 62;

  static const double _headRadius = 20;
  static const double _headCenterX = 24;
  static const double _headCenterY = 24;

  /// Mapbox style image id for a type drawn in a colour. The default colour
  /// keeps the original `wp-<type>` id; custom colours get their own id
  /// (`wp-<type>-RRGGBB`) so two pins of one type never share a sprite.
  static String imageId(String typeId, [String? colorHex]) {
    final hex = WaypointColors.normalize(colorHex);
    if (hex == null || hex == WaypointColors.toHex(kWaypointAccent)) {
      return 'wp-$typeId';
    }
    return 'wp-$typeId-${hex.substring(1)}';
  }

  static final Map<String, ui.Picture> _glyphs = {};
  static final Map<String, Size> _glyphSizes = {};

  /// Parses (and caches) a bundled SVG glyph.
  static Future<ui.Picture> _glyph(String asset) async {
    final cached = _glyphs[asset];
    if (cached != null) return cached;
    final info = await vg.loadPicture(SvgAssetLoader(asset), null);
    _glyphs[asset] = info.picture;
    _glyphSizes[asset] = info.size;
    return info.picture;
  }

  /// Teardrop outline: a circle head tapering to a tip at the bottom edge.
  static Path teardrop() {
    const cx = _headCenterX, cy = _headCenterY, r = _headRadius;
    const tipY = logicalHeight - 1.0;
    const d = tipY - cy; // centre -> tip distance
    final theta = math.acos(r / d); // tangent point angle from straight down
    final tx = r * math.sin(theta);
    final ty = r * math.cos(theta);
    // Angle of the right tangent point, measured from +x (y points down).
    final a1 = math.atan2(ty, tx);
    final sweep = -(2 * math.pi - (math.pi - 2 * a1));
    return Path()
      ..moveTo(cx, tipY)
      ..lineTo(cx + tx, cy + ty)
      ..arcTo(
        Rect.fromCircle(center: const Offset(cx, cy), radius: r),
        a1,
        sweep,
        false,
      )
      ..close();
  }

  /// PNG for the Mapbox style (MbxImage wants encoded image data).
  static Future<WaypointPinImage> render(
    WaypointType type, {
    double pixelRatio = 3,
    Color color = kWaypointAccent,
  }) async {
    final image = await _draw(type, pixelRatio, color);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final out = WaypointPinImage(
      width: image.width,
      height: image.height,
      pixelRatio: pixelRatio,
      png: data!.buffer.asUint8List(),
    );
    image.dispose();
    return out;
  }

  /// Raw RGBA pixels of the same drawing (for tests).
  @visibleForTesting
  static Future<({int width, int height, Uint8List rgba})> renderPixels(
    WaypointType type, {
    double pixelRatio = 3,
    Color color = kWaypointAccent,
  }) async {
    final image = await _draw(type, pixelRatio, color);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final out = (
      width: image.width,
      height: image.height,
      rgba: data!.buffer.asUint8List(),
    );
    image.dispose();
    return out;
  }

  static Future<ui.Image> _draw(
    WaypointType type,
    double pixelRatio,
    Color color,
  ) async {
    final glyph = await _glyph(type.asset);
    final glyphSize = _glyphSizes[type.asset]!;

    final w = (logicalWidth * pixelRatio).round();
    final h = (logicalHeight * pixelRatio).round();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    );
    canvas.scale(pixelRatio);

    final pin = teardrop();
    // Soft shadow, then body, then a thin white ring for contrast on imagery.
    canvas.drawPath(
      pin.shift(const Offset(0, 1.5)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.drawPath(pin, Paint()..color = color);
    final light = WaypointColors.isLight(color);
    canvas.drawPath(
      pin,
      Paint()
        ..color = light ? const Color(0xFF1C1C1E) : Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );

    // White glyph, scaled to fit a square box centred in the head.
    const box = 23.0;
    final scale = box / math.max(glyphSize.width, glyphSize.height);
    canvas.save();
    canvas.translate(
      _headCenterX - glyphSize.width * scale / 2,
      _headCenterY - glyphSize.height * scale / 2,
    );
    canvas.scale(scale);
    canvas.saveLayer(
      Offset.zero & glyphSize,
      Paint()
        ..colorFilter = ColorFilter.mode(
          WaypointColors.glyphOn(color),
          BlendMode.srcIn,
        ),
    );
    canvas.drawPicture(glyph);
    canvas.restore();
    canvas.restore();

    return recorder.endRecording().toImage(w, h);
  }
}
