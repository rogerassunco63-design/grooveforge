import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:grooveforge_plugin_ui/grooveforge_plugin_ui.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/song_stem.dart';
import '../services/mixer_controls.dart';
import '../services/rack_state.dart';
import '../services/song_analyser.dart';
import '../services/song_player.dart';
import '../services/stem_separator.dart';
import '../widgets/mixer/mixer_learn_strip.dart';
import '../widgets/player/chord_row.dart';
import '../widgets/player/mini_player.dart';
import '../widgets/player/now_playing.dart' show SongPositionBar;
import '../widgets/player/stem_strip.dart';

/// The mixer of a song that was split: one strip for each instrument, and the
/// master of the song.
class StemsScreen extends StatefulWidget {
  /// Creates the mixer of the song now open.
  const StemsScreen({super.key});

  @override
  State<StemsScreen> createState() => _StemsScreenState();
}

class _StemsScreenState extends State<StemsScreen> {
  /// Width from which the six strips stand side by side.
  static const double _wide = 600;

  /// Under this height the title bar shrinks: a phone lying on its side.
  static const double _short = 480;

  final SongPlayer _player = SongPlayer.instance;
  late final MixerControls _controls = context.read<RackState>().mixer.controls;

  @override
  void dispose() {
    _controls.setLearning(false);
    super.dispose();
  }

  /// Mutes [stem], or brings it back: to play or sing in its place.
  void _toggleMute(SongStem stem) =>
      _player.updateStem(stem, (mix) => mix.copyWith(muted: !mix.muted));

  /// Makes the song whole again, after asking, and leaves.
  Future<void> _discard() async {
    final l10n = AppLocalizations.of(context)!;
    final id = _player.song?.id;
    if (id == null) return;
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.stemsDiscard),
        content: Text(l10n.stemsDiscardHint),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.actionCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.rackRemove),
          ),
        ],
      ),
    );
    if (isSure != true || !mounted) return;
    Navigator.pop(context);
    await StemSeparator.instance.discard(id);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_player, _controls, SongAnalyser.instance]),
        builder: (context, _) {
          final size = MediaQuery.sizeOf(context);
          final barHeight = size.height < _short ? 40.0 : null;
          final isWide = size.width >= _wide;
          return Scaffold(
            appBar: _controls.isLearning
                ? buildLearningBar(context, _controls, height: barHeight)
                : _bar(barHeight, isWide),
            body: SafeArea(
              top: false,
              child: Column(
                children: [
                  if (!isWide) SizedBox(height: 44, child: _shortcuts()),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(child: _buildStrips(isWide)),
                        if (!_controls.isLearning) _SongMaster(player: _player),
                      ],
                    ),
                  ),
                  if (!isWide) ChordRow(player: _player, height: 48),
                  SizedBox(height: 36, child: SongPositionBar(player: _player)),
                ],
              ),
            ),
          );
        },
      );

  AppBar _bar(double? height, bool isWide) {
    final l10n = AppLocalizations.of(context)!;
    final hasChords = SongAnalyser.instance.of(_player.song) != null;
    return AppBar(
      toolbarHeight: height,
      titleSpacing: 0,
      title: MiniPlayer(
        player: _player,
        showsChord: false,
        // On its side, a phone has no height to give them below.
        middle: isWide && hasChords
            ? ChordRow(player: _player, height: 40)
            : null,
        onOpen: () => Navigator.pop(context),
      ),
      actions: [
        if (isWide) _shortcuts(),
        IconButton(
          icon: const Icon(Icons.settings_input_component),
          tooltip: l10n.mixerLearn,
          onPressed: () => _controls.setLearning(true),
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: l10n.stemsDiscard,
          onPressed: _discard,
        ),
      ],
    );
  }

  /// What is wanted most often, in one touch.
  Widget _shortcuts() {
    final l10n = AppLocalizations.of(context)!;
    final stems = _player.song?.stems;
    Widget without(SongStem stem, String name) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FilterChip(
            showCheckmark: false,
            label: Text(name),
            selected: stems?[stem]?.muted ?? false,
            onSelected: (_) => _toggleMute(stem),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        without(SongStem.vocals, l10n.stemsNoVocals),
        without(SongStem.piano, l10n.stemsNoPiano),
        TextButton(
          onPressed: _player.resetStems,
          child: Text(l10n.stemsReset),
        ),
      ],
    );
  }

  /// The strips: in a line, or in two on a phone held upright.
  Widget _buildStrips(bool isWide) {
    final rows = isWide
        ? [SongStem.values]
        : [SongStem.values.sublist(0, 3), SongStem.values.sublist(3)];
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Column(
        children: [
          for (final row in rows)
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final stem in row)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: _buildStrip(stem),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStrip(SongStem stem) => _controls.isLearning
      ? MixerLearnStrip(
          controls: _controls,
          title: stemName(AppLocalizations.of(context)!, stem),
          color: stemColor(stem),
          targets: MixerLearnStrip.stemTargetsOf(stem.index),
        )
      : StemStrip(player: _player, stem: stem);
}

/// The level of the whole song: the player's own, apart from the instruments
/// played over it.
class _SongMaster extends StatelessWidget {
  const _SongMaster({required this.player});

  final SongPlayer player;

  /// Height the fader's number takes under its track.
  static const double _labelHeight = 28;

  @override
  Widget build(BuildContext context) => Container(
        width: 66,
        margin: const EdgeInsets.fromLTRB(0, 5, 6, 5),
        decoration: BoxDecoration(
          color: const Color(0xFF2A2833),
          border: Border.all(color: Colors.white38),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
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
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => Center(
                  child: GFFader(
                    value: player.volume.toDouble(),
                    min: 0,
                    max: 127,
                    origin: SongPlayer.defaultVolume / 127,
                    label: '${player.volume}',
                    scale: 1.3,
                    height: max(40, constraints.maxHeight - _labelHeight),
                    onChanged: (value) => player.setVolume(value.round()),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}
