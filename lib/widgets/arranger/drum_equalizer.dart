import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:grooveforge_plugin_ui/grooveforge_plugin_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../models/arranger_style.dart';
import '../../models/drum_piece.dart';
import '../../services/arranger.dart';
import 'arranger_look.dart';

/// The drums of the rhythm, each with its fader, side by side as in an
/// equalizer: slide sideways for more. A touch on a name strikes the drum.
class DrumEqualizer extends StatelessWidget {
  /// Creates the faders of [arranger].
  const DrumEqualizer({super.key, required this.arranger});

  final Arranger arranger;

  /// Width of a drum.
  static const double _width = 66;

  /// Height kept for the names.
  static const double _nameHeight = 32;

  /// Height the number takes under a fader.
  static const double _labelHeight = 24;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: ArrangerLook.screen,
          border: Border.all(color: ArrangerLook.cyan.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final piece in arranger.pieces)
              SizedBox(
                width: _width,
                child: _drum(AppLocalizations.of(context)!, piece),
              ),
            Center(
              child: IconButton(
                icon: const Icon(Icons.restart_alt),
                tooltip: AppLocalizations.of(context)!.arrangerDrumsReset,
                onPressed: arranger.resetLevels,
              ),
            ),
          ],
        ),
      );

  Widget _drum(AppLocalizations l10n, DrumPiece piece) {
    final level = arranger.levelOf(piece);
    return Column(
      children: [
        SizedBox(
          height: _nameHeight,
          width: _width,
          child: InkWell(
            onTap: () => arranger.strike(piece),
            child: Center(
              child: Text(
                _nameOf(l10n, piece),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.1,
                  fontWeight: FontWeight.bold,
                  color: piece.part == ArrangerPart.drums
                      ? ArrangerLook.amber
                      : ArrangerLook.cyan,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => Center(
              child: GFFader(
                value: level.toDouble(),
                min: 0,
                max: DrumPiece.maxLevel.toDouble(),
                // A double tap brings it back to as the style has it.
                origin: 100 / DrumPiece.maxLevel,
                label: '$level%',
                height: max(40, constraints.maxHeight - _labelHeight),
                onChanged: (value) => arranger.setLevel(piece, value.round()),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// What the style calls [piece], or its name in the General MIDI kit.
  static String _nameOf(AppLocalizations l10n, DrumPiece piece) =>
      piece.name ??
      switch (piece.gmKey) {
        35 || 36 => l10n.drumKick,
        37 => l10n.drumSideStick,
        38 || 40 => l10n.drumSnare,
        39 => l10n.drumClap,
        42 || 44 => l10n.drumHiHat,
        46 => l10n.drumOpenHiHat,
        41 || 43 || 45 || 47 || 48 || 50 => l10n.drumTom,
        49 || 52 || 55 || 57 => l10n.drumCrash,
        51 || 53 || 59 => l10n.drumRide,
        54 => l10n.drumTambourine,
        56 => l10n.drumCowbell,
        60 || 61 => l10n.drumBongo,
        62 || 63 || 64 => l10n.drumConga,
        67 || 68 => l10n.drumAgogo,
        69 || 70 || 82 => l10n.drumShaker,
        80 || 81 => l10n.drumTriangle,
        _ => l10n.drumOther(piece.gmKey),
      };
}
