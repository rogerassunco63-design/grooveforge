import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/keyboard_mix.dart';
import '../../models/song_stem.dart';
import '../../services/song_player.dart';
import 'stem_strip.dart' show stemColor, stemIcon, stemName;

/// The level of each instrument of a split song, one line each: what is
/// wanted most while playing. The rest is in their mixer.
class StemSliders extends StatelessWidget {
  /// Creates the lines for the song open in [player].
  const StemSliders({super.key, required this.player});

  final SongPlayer player;

  /// Tallest a line grows, for the lines to read as one group.
  static const double _tallest = 56;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final stem in SongStem.values)
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: _tallest),
                child: _StemLine(player: player, stem: stem),
              ),
            ),
        ],
      );
}

/// One instrument: its name, which a touch mutes, and its level.
class _StemLine extends StatelessWidget {
  const _StemLine({required this.player, required this.stem});

  final SongPlayer player;
  final SongStem stem;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final mix = player.song?.stems?[stem] ?? const KeyboardMix();
    final isAudible = player.isStemAudible(stem);
    final color = isAudible ? stemColor(stem) : Colors.white30;
    return Row(
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => player.updateStem(
            stem,
            (mix) => mix.copyWith(muted: !mix.muted),
          ),
          child: SizedBox(
            width: 116,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Icon(
                  mix.muted ? Icons.volume_off : stemIcon(stem),
                  color: color,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stemName(l10n, stem),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: isAudible ? null : Colors.white38),
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Slider(
            value: mix.volume.toDouble(),
            max: 127,
            activeColor: color,
            onChanged: (value) => player.updateStem(
              stem,
              (mix) => mix.copyWith(volume: value.round()),
            ),
          ),
        ),
      ],
    );
  }
}
