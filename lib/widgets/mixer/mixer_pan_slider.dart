import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/keyboard_mix.dart';

/// A part's place between the left and right speakers.
class MixerPanSlider extends StatelessWidget {
  /// Shows [pan] (0–127, 64 in the middle) and reports a new one.
  const MixerPanSlider({super.key, required this.pan, required this.onChanged});

  final int pan;
  final ValueChanged<int> onChanged;

  /// How close to the middle counts as the middle: a finger cannot stop on
  /// one step out of 128, and a slightly off-centre piano sounds wrong.
  static const int _centreSnap = 5;

  /// Rounds the slider's position, caught by the middle when it is near.
  static int _snap(double value) {
    final step = value.round();
    final offset = (step - KeyboardMix.centrePan).abs();
    return offset <= _centreSnap ? KeyboardMix.centrePan : step;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 30,
        child: Semantics(
          label: AppLocalizations.of(context)!.mixerPan,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              activeTrackColor: Colors.white24,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white70,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              value: pan.toDouble(),
              max: 127,
              onChanged: (value) => onChanged(_snap(value)),
            ),
          ),
        ),
      );
}
