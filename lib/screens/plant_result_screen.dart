import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import '../blocs/plant_cubit.dart';
import '../models/plant_result.dart';
import '../services/ai_poi_mapper.dart';
import '../services/ai_waypoint_service.dart';
import '../services/plant_forage_service.dart';
import '../services/plant_safety_service.dart';
import '../widgets/drop_pin_button.dart';
import '../widgets/plant_caution_banner.dart';
import '../widgets/missing_photo_placeholder.dart';

/// Full-screen results page showing the photo and ranked species predictions.
class PlantResultScreen extends StatefulWidget {
  final PlantResult result;

  /// If true, the result is already saved — show view-only mode.
  final bool viewOnly;

  const PlantResultScreen({
    super.key,
    required this.result,
    this.viewOnly = false,
  });

  @override
  State<PlantResultScreen> createState() => _PlantResultScreenState();
}

class _PlantResultScreenState extends State<PlantResultScreen> {
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    PlantForageService.init().then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _exportToGallery() async {
    setState(() => _exporting = true);
    try {
      final file = File(widget.result.imagePath);
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final original = frame.image;

      // For classification, export the original image as-is (no bounding boxes)
      final pngBytes = await original.toByteData(
        format: ui.ImageByteFormat.png,
      );

      if (pngBytes == null) throw Exception('Failed to encode image');

      final tmpDir = await getTemporaryDirectory();
      final tmpFile = File(
        '${tmpDir.path}/atlix_plant_${widget.result.id}.png',
      );
      await tmpFile.writeAsBytes(pngBytes.buffer.asUint8List());
      await Gal.putImage(tmpFile.path);
      await tmpFile.delete();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Image saved to gallery'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save image: $e'),
            backgroundColor: Colors.red[700],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: AppBar(
        title: Text('${widget.result.partLabel} ID'),
        backgroundColor: Colors.grey[850],
        foregroundColor: Colors.white,
        actions: [
          if (AiPoiMapper.canPinPlant(widget.result))
            DropPinButton(
              onDrop: () => AiWaypointService.instance.dropPlant(widget.result),
            ),
          IconButton(
            icon: _exporting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.ios_share, color: Colors.white),
            tooltip: 'Save image to gallery',
            onPressed: _exporting ? null : _exportToGallery,
          ),
        ],
      ),
      body: Column(
        children: [
          // Photo (no bounding boxes — classification, not detection)
          Expanded(flex: 3, child: _PlantImage(result: widget.result)),

          // Species predictions list
          Expanded(flex: 2, child: _PredictionsList(result: widget.result)),

          // Action bar
          if (!widget.viewOnly)
            SafeArea(top: false, child: _ActionBar(result: widget.result)),
        ],
      ),
    );
  }
}

/// Shows the captured plant image with badges.
class _PlantImage extends StatelessWidget {
  final PlantResult result;
  const _PlantImage({required this.result});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.black,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            File(result.imagePath),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const MissingPhotoPlaceholder(),
          ),

          // Plant part badge
          Positioned(
            top: 8,
            left: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(result.partIcon, color: Colors.green, size: 14),
                  const SizedBox(width: 4),
                  Text(
                    result.partLabel,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),

          // Prediction count badge
          if (result.predictions.isNotEmpty)
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${result.predictions.length} match${result.predictions.length == 1 ? '' : 'es'}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Ranked species list sorted by display score with wildlife forage intelligence.
class _PredictionsList extends StatefulWidget {
  final PlantResult result;
  const _PredictionsList({required this.result});

  @override
  State<_PredictionsList> createState() => _PredictionsListState();
}

class _PredictionsListState extends State<_PredictionsList> {
  int _selectedIndex = 0;

  /// Hazard for the selected prediction, else the first hazardous one among
  /// the top candidates.
  PlantHazardMatch? _cautionFor(int selectedIdx) {
    final preds = widget.result.predictions;
    final selected = preds[selectedIdx];
    final hazard = PlantSafetyService.lookup(
      scientificName: selected.className,
      commonName: selected.commonName,
    );
    if (hazard != null) return PlantHazardMatch(hazard, selectedIdx);
    return PlantSafetyService.checkCandidates([
      for (final p in preds)
        (scientificName: p.className, commonName: p.commonName),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.result.predictions.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off, color: Colors.white38, size: 48),
            SizedBox(height: 8),
            Text(
              'No species identified',
              style: TextStyle(color: Colors.white54, fontSize: 16),
            ),
            SizedBox(height: 4),
            Text(
              'Try a clearer photo or different angle',
              style: TextStyle(color: Colors.white38, fontSize: 13),
            ),
          ],
        ),
      );
    }

    final topScore = widget.result.topPrediction?.displayScore ?? 0;
    final selectedIdx = _selectedIndex.clamp(
      0,
      widget.result.predictions.length - 1,
    );
    final selectedPred = widget.result.predictions[selectedIdx];
    final selectedDisplayName = selectedPred.commonName != null
        ? selectedPred.commonName!
        : PlantResult.formatSpeciesName(selectedPred.className);
    final selectedForage = selectedPred.forageInfo ??
        PlantForageService.lookup(selectedPred.className);
    final caution = _cautionFor(selectedIdx);

    return Column(
      children: [
        // Toxic / hazardous plant caution (selected or a top candidate)
        if (caution != null)
          PlantCautionBanner(
            match: caution,
            isSelected: caution.candidateIndex == selectedIdx,
          ),

        // Low confidence disclaimer
        if (topScore < kPlantLowConfidenceThreshold)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: Colors.amber.withValues(alpha: 0.15),
            child: const Row(
              children: [
                Icon(Icons.warning_amber, color: Colors.amber, size: 18),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Low confidence — results may be inaccurate',
                    style: TextStyle(color: Colors.amber, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),

        // Low confidence: offer the top 3 candidates to pick from
        if (topScore < kPlantLowConfidenceThreshold &&
            widget.result.predictions.length > 1)
          _TopCandidatesPicker(
            predictions: widget.result.predictions.take(3).toList(),
            selectedIndex: selectedIdx,
            onSelected: (index) {
              if (_selectedIndex != index) {
                setState(() => _selectedIndex = index);
              }
            },
          ),

        // Featured Wildlife Forage Section for the identified / selected plant
        if (selectedForage != null && selectedForage.animals.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
            child: _WildlifeForageCard(
              forage: selectedForage,
              plantName: selectedDisplayName,
              rankNumber: selectedIdx + 1,
            ),
          ),

        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            itemCount: widget.result.predictions.length,
            separatorBuilder: (_, _) =>
                const Divider(color: Colors.white12, height: 1),
            itemBuilder: (context, index) {
              final pred = widget.result.predictions[index];
              final displayName = pred.commonName != null
                  ? pred.commonName!
                  : PlantResult.formatSpeciesName(pred.className);
              final scientificName = PlantResult.formatSpeciesName(
                pred.className,
              );
              final hasCommonName = pred.commonName != null;
              final pct = (pred.displayScore * 100).toStringAsFixed(1);
              final color = _colorForConfidence(pred.displayScore);
              final isSelected = index == selectedIdx;
              final itemForage = pred.forageInfo ??
                  PlantForageService.lookup(pred.className);

              return InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  if (_selectedIndex != index) {
                    setState(() => _selectedIndex = index);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 6,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Colors.green.withValues(alpha: 0.08)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: isSelected
                        ? Border.all(
                            color: Colors.green.withValues(alpha: 0.25),
                          )
                        : null,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // Rank number
                      SizedBox(
                        width: 28,
                        child: Text(
                          '#${index + 1}',
                          style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),

                      // Species name + confidence bar + forage summary
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    displayName,
                                    style: TextStyle(
                                      color: isSelected
                                          ? Colors.white
                                          : Colors.white.withValues(alpha: 0.9),
                                      fontSize: 15,
                                      fontWeight: isSelected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (itemForage != null &&
                                    itemForage.animals.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 4),
                                    child: Icon(
                                      Icons.pets,
                                      size: 13,
                                      color: Colors.greenAccent.withValues(
                                        alpha: 0.8,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            if (hasCommonName)
                              Text(
                                scientificName,
                                style: const TextStyle(
                                  color: Colors.white38,
                                  fontSize: 12,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: pred.displayScore.clamp(0.0, 1.0),
                                backgroundColor: Colors.white12,
                                color: color,
                                minHeight: 6,
                              ),
                            ),
                            if (itemForage != null &&
                                itemForage.animals.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Eaten by: ${itemForage.animals.take(3).join(', ')}${itemForage.animals.length > 3 ? '...' : ''}',
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 11,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(width: 12),

                      // Percentage
                      Text(
                        '$pct%',
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Color _colorForConfidence(double conf) {
    if (conf >= 0.7) return Colors.green;
    if (conf >= 0.4) return Colors.amber;
    return Colors.red;
  }
}

/// Compact top-3 candidate picker shown when the top result is low confidence.
/// Tapping a candidate selects it, so its details and forage card are shown
/// exactly as for the top result.
class _TopCandidatesPicker extends StatelessWidget {
  final List<PlantPrediction> predictions;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const _TopCandidatesPicker({
    required this.predictions,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Not sure? Pick the best match:',
            style: TextStyle(color: Colors.white60, fontSize: 12),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (int i = 0; i < predictions.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(child: _buildCandidate(i)),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCandidate(int index) {
    final pred = predictions[index];
    final displayName = pred.commonName != null
        ? pred.commonName!
        : PlantResult.formatSpeciesName(pred.className);
    final pct = (pred.displayScore * 100).toStringAsFixed(1);
    final isSelected = index == selectedIndex;

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onSelected(index),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? Colors.green.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? Colors.green.withValues(alpha: 0.5)
                : Colors.white12,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '#${index + 1}',
              style: TextStyle(
                color: isSelected ? Colors.greenAccent : Colors.white38,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              displayName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.9),
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '$pct%',
              style: const TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// Card displaying rich wildlife forage information for an identified species.
class _WildlifeForageCard extends StatelessWidget {
  final PlantForageInfo forage;
  final String plantName;
  final int rankNumber;

  const _WildlifeForageCard({
    required this.forage,
    required this.plantName,
    required this.rankNumber,
  });

  @override
  Widget build(BuildContext context) {
    if (forage.animals.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.grey[850],
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.pets, color: Colors.greenAccent, size: 15),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Wildlife Food Value (#$rankNumber $plantName)',
                  style: const TextStyle(
                    color: Colors.greenAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.2,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (forage.forageValue != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: Colors.green.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    forage.forageValue!,
                    style: const TextStyle(
                      color: Colors.greenAccent,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black45,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  forage.sourceType,
                  style: const TextStyle(color: Colors.white38, fontSize: 9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          RichText(
            text: TextSpan(
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                height: 1.35,
              ),
              children: [
                const TextSpan(
                  text: 'Eaten by: ',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                TextSpan(
                  text: forage.animals.join(', '),
                  style: const TextStyle(
                    color: Colors.white70,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          if (forage.partsEaten != null && forage.partsEaten!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              forage.partsEaten!,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 11,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          if (forage.sourceTitle != null) ...[
            const SizedBox(height: 5),
            Text(
              'Source: ${forage.sourceTitle!}',
              style: const TextStyle(
                color: Colors.white38,
                fontSize: 10,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

/// Bottom action bar: Retake / Done.
class _ActionBar extends StatelessWidget {
  final PlantResult result;
  const _ActionBar({required this.result});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: Colors.grey[850],
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.camera_alt),
              label: const Text('Retake'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white70,
                side: const BorderSide(color: Colors.white24),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () {
                Navigator.pop(context);
                context.read<PlantCubit>().capture(result.plantPart);
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: BlocBuilder<PlantCubit, PlantState>(
              builder: (context, state) {
                final isSaving = state is PlantClassifying;
                final isSaved = state is PlantDone && state.saved;
                return ElevatedButton.icon(
                  icon: isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.black,
                          ),
                        )
                      : Icon(isSaved ? Icons.check : Icons.save),
                  label: Text(isSaved ? 'Saved' : 'Done'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isSaved
                        ? Colors.green
                        : Colors.orangeAccent,
                    foregroundColor: isSaved ? Colors.white : Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: isSaved
                      ? () {
                          context.read<PlantCubit>().clear();
                          Navigator.pop(context);
                        }
                      : () async {
                          await context.read<PlantCubit>().saveResult();
                        },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
