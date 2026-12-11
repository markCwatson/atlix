import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';
import 'gpx_parser.dart';
import 'gpx_writer.dart';

/// A GPX file the user picked: its text and a fallback route name.
typedef PickedGpx = ({String text, String fallbackName});

/// Platform glue for GPX: picking a file to import and sharing an export.
class GpxFiles {
  /// Largest file we'll read (a very long, dense track is a few MB).
  static const maxBytes = 25 * 1024 * 1024;

  const GpxFiles._();

  /// Let the user pick a `.gpx` file. Returns null if they cancel.
  /// Throws [GpxFormatException] for files that are too big or not text.
  static Future<PickedGpx?> pick() async {
    // FileType.any: iOS has no system type for .gpx, so a custom filter
    // would grey the files out. The parser rejects anything that isn't GPX.
    final files = await FilePicker.pickFiles(dialogTitle: 'Import GPX');
    if (files.isEmpty) return null;
    final file = files.first;
    final size = await file.length();
    if (size != null && size > maxBytes) {
      throw const GpxFormatException('This file is too large to import.');
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > maxBytes) {
      throw const GpxFormatException('This file is too large to import.');
    }
    final name = file.name.replaceFirst(
      RegExp(r'\.gpx$', caseSensitive: false),
      '',
    );
    return (text: utf8.decode(bytes, allowMalformed: true), fallbackName: name);
  }

  static Future<void> shareRoute(BuildContext context, GpxRoute route) =>
      _share(context, route.name, GpxWriter.route(route));

  static Future<void> shareHike(BuildContext context, HikeTrack track) =>
      _share(context, track.name, GpxWriter.hike(track));

  static Future<void> _share(
    BuildContext context,
    String name,
    String xml,
  ) async {
    // iPad needs an anchor rect for the share popover.
    final box = context.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${GpxWriter.fileNameFor(name)}');
    await file.writeAsString(xml, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/gpx+xml')],
        subject: name,
        sharePositionOrigin: origin,
      ),
    );
  }
}
