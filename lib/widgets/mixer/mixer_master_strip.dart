import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:grooveforge_plugin_ui/grooveforge_plugin_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/audio_engine.dart';

/// The master fader: the level of every keyboard together, the same one as
/// the gain knob of the rack's audio bar.
class MixerMasterStrip extends StatelessWidget {
  /// Creates the master strip.
  const MixerMasterStrip({super.key});

  /// Width of the strip, with its margin.
  static const double _width = 68;

  /// Under this height the fader is drawn larger, like those of the parts.
  static const double _shortHeight = 420;

  /// Height the fader's number takes under its track.
  static const double _labelHeight = 28;

  @override
  Widget build(BuildContext context) {
    final engine = context.read<AudioEngine>();
    return Container(
      width: _width,
      margin: const EdgeInsets.fromLTRB(0, 8, 8, 8),
      decoration: BoxDecoration(
        color: const Color(0xFF2A2833),
        border: Border.all(color: Colors.white38),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                AppLocalizations.of(context)!.mixerMaster,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          Expanded(child: _fader(engine)),
        ],
      ),
    );
  }

  /// The fader, in percent of the calibrated level: 100 is the reference.
  Widget _fader(AudioEngine engine) => LayoutBuilder(
        builder: (context, constraints) => ValueListenableBuilder<double>(
          valueListenable: engine.fluidSynthGain,
          builder: (context, gain, _) => Center(
            child: GFFader(
              value: gain,
              min: 0,
              max: AudioEngine.kFluidSynthGainMax,
              // A double tap goes back to the calibrated level.
              origin: 1 / AudioEngine.kFluidSynthGainMax,
              label: '${(gain * 100).round()}',
              scale: constraints.maxHeight < _shortHeight ? 1.5 : 1,
              height: max(40, constraints.maxHeight - _labelHeight),
              onChanged: (value) => engine.fluidSynthGain.value = value,
            ),
          ),
        ),
      );
}
