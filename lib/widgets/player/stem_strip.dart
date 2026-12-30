import 'dart:async';
import 'dart:math' show max, sqrt;

import 'package:flutter/material.dart';
import 'package:grooveforge_plugin_ui/grooveforge_plugin_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../models/keyboard_mix.dart';
import '../../models/song_stem.dart';
import '../../services/song_player.dart';
import '../mixer/mixer_pan_slider.dart';
import '../mixer/mixer_strip.dart' show StripSwitch, partColor;

/// The name of [stem].
String stemName(AppLocalizations l10n, SongStem stem) => switch (stem) {
      SongStem.vocals => l10n.stemVocals,
      SongStem.drums => l10n.stemDrums,
      SongStem.bass => l10n.stemBass,
      SongStem.piano => l10n.stemPiano,
      SongStem.guitar => l10n.stemGuitar,
      SongStem.other => l10n.stemOther,
    };

/// The picture of [stem].
IconData _stemIcon(SongStem stem) => switch (stem) {
      SongStem.vocals => Icons.mic,
      SongStem.drums => Icons.album,
      SongStem.bass => Icons.graphic_eq,
      SongStem.piano => Icons.piano,
      SongStem.guitar => Icons.music_note,
      SongStem.other => Icons.queue_music,
    };

/// The colour of [stem], from those of the mixer's parts.
Color stemColor(SongStem stem) => partColor(stem.index + 1);

/// One instrument of the song: its switches, pan, fader and meter, laid out
/// like a part of the mixer.
class StemStrip extends StatelessWidget {
  /// Creates the strip of [stem] in the song open in [player].
  const StemStrip({super.key, required this.player, required this.stem});

  final SongPlayer player;
  final SongStem stem;

  /// Replaces the mix of this instrument.
  void _update(KeyboardMix Function(KeyboardMix mix) change) =>
      player.updateStem(stem, change);

  /// Least width in which the switches fit beside the fader.
  static const double _besideWidth = 108;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => _buildStrip(
          context,
          isBeside: constraints.maxWidth >= _besideWidth,
        ),
      );

  /// The strip, with its switches beside the fader or over it.
  Widget _buildStrip(BuildContext context, {required bool isBeside}) {
    final mix = player.song?.stems?[stem] ?? const KeyboardMix();
    final color = stemColor(stem);
    final isAudible = player.isStemAudible(stem);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF1E1D26),
        border: Border.all(
          color: color.withValues(alpha: isAudible ? 0.6 : 0.15),
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          _StemHeader(stem: stem, color: color, isAudible: isAudible),
          if (!isBeside)
            SizedBox(
              height: 44,
              child: _buildSwitches(context, mix, Axis.horizontal),
            ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (isBeside)
                  Expanded(child: _buildSwitches(context, mix, Axis.vertical)),
                _StemMeter(player: player, stem: stem, color: color),
                SizedBox(
                  width: 56,
                  child: _StemFader(
                    mix: mix,
                    isAudible: isAudible,
                    onChanged: (volume) =>
                        _update((mix) => mix.copyWith(volume: volume)),
                  ),
                ),
              ],
            ),
          ),
          MixerPanSlider(
            pan: mix.pan,
            onChanged: (pan) => _update((mix) => mix.copyWith(pan: pan)),
          ),
        ],
      ),
    );
  }

  /// Mute and solo, one after the other along [axis], as large as they can be.
  Widget _buildSwitches(BuildContext context, KeyboardMix mix, Axis axis) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 0, 0),
      child: Flex(
        direction: axis,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: StripSwitch(
              tooltip: l10n.mixerMute,
              label: l10n.mixerMuteShort,
              icon: mix.muted ? Icons.volume_off : Icons.volume_up,
              isOn: mix.muted,
              color: Colors.redAccent,
              onTap: () => _update((mix) => mix.copyWith(muted: !mix.muted)),
            ),
          ),
          Expanded(
            child: StripSwitch(
              tooltip: l10n.mixerSolo,
              label: l10n.mixerSoloShort,
              icon: Icons.headphones,
              isOn: mix.solo,
              color: Colors.amber,
              onTap: () => _update((mix) => mix.copyWith(solo: !mix.solo)),
            ),
          ),
        ],
      ),
    );
  }
}

/// The instrument's picture and name, dimmed while it is not heard.
class _StemHeader extends StatelessWidget {
  const _StemHeader({
    required this.stem,
    required this.color,
    required this.isAudible,
  });

  final SongStem stem;
  final Color color;
  final bool isAudible;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: isAudible ? 1 : 0.45,
        child: Container(
          height: 34,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.18),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(7)),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                Icon(_stemIcon(stem), size: 18, color: color),
                const SizedBox(width: 6),
                Text(
                  stemName(AppLocalizations.of(context)!, stem),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// The level, as long as the strip allows. A double tap puts it back.
class _StemFader extends StatelessWidget {
  const _StemFader({
    required this.mix,
    required this.isAudible,
    required this.onChanged,
  });

  final KeyboardMix mix;
  final bool isAudible;
  final ValueChanged<int> onChanged;

  /// Height the fader's number takes under its track.
  static const double _labelHeight = 28;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => Center(
          child: Opacity(
            opacity: isAudible ? 1 : 0.4,
            child: GFFader(
              value: mix.volume.toDouble(),
              min: 0,
              max: 127,
              origin: KeyboardMix.defaultVolume / 127,
              label: '${mix.volume}',
              scale: 1.3,
              height: max(40, constraints.maxHeight - _labelHeight),
              onChanged: (value) => onChanged(value.round()),
            ),
          ),
        ),
      );
}

/// How loud the instrument is right now.
class _StemMeter extends StatefulWidget {
  const _StemMeter({
    required this.player,
    required this.stem,
    required this.color,
  });

  final SongPlayer player;
  final SongStem stem;
  final Color color;

  @override
  State<_StemMeter> createState() => _StemMeterState();
}

class _StemMeterState extends State<_StemMeter> {
  /// The level shown, from 0 to 1. Apart from the rest of the strip, which
  /// would otherwise be drawn again fifteen times a second.
  final ValueNotifier<double> _level = ValueNotifier(0);
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 66), (_) => _read());
  }

  @override
  void dispose() {
    _timer.cancel();
    _level.dispose();
    super.dispose();
  }

  /// Rises at once and falls slowly, as the eye expects of a meter.
  void _read() {
    final peak = widget.player.takeStemPeak(widget.stem);
    // A square root spreads the quiet sounds out, somewhat as the ear does.
    final now = sqrt(peak.clamp(0.0, 1.0));
    final next = max(now, _level.value * 0.8);
    _level.value = next < 0.01 ? 0 : next;
  }

  @override
  Widget build(BuildContext context) => Container(
        width: 7,
        margin: const EdgeInsets.fromLTRB(4, 8, 0, 8),
        alignment: Alignment.bottomCenter,
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(3),
        ),
        child: ValueListenableBuilder<double>(
          valueListenable: _level,
          builder: (context, level, _) => FractionallySizedBox(
            heightFactor: level,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: level > 0.95 ? Colors.redAccent : widget.color,
                borderRadius: BorderRadius.circular(3),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
}
