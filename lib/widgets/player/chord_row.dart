import 'package:flutter/material.dart';

import '../../models/song.dart';
import '../../models/song_analysis.dart';
import '../../services/song_analyser.dart';
import '../../services/song_player.dart';

/// The chords of the song now open, a square for each beat, sliding by as it
/// plays. A touch on a beat plays from there.
///
/// Nothing at all for a song that was not listened to yet.
class ChordRow extends StatefulWidget {
  /// Creates the row of [player], [height] tall.
  const ChordRow({super.key, required this.player, this.height = 56});

  final SongPlayer player;
  final double height;

  @override
  State<ChordRow> createState() => _ChordRowState();
}

class _ChordRowState extends State<ChordRow> {
  static const double _beatWidth = 48;

  /// Squares already played that stay in sight.
  static const double _pastBeats = 1.5;

  final ScrollController _scroll = ScrollController();

  /// The beat now sounding, −1 before the first.
  int _now = -1;

  SongPlayer get _player => widget.player;
  SongAnalysis? get _analysis => SongAnalyser.instance.of(_player.song);

  @override
  void initState() {
    super.initState();
    _player.position.addListener(_follow);
  }

  @override
  void dispose() {
    _player.position.removeListener(_follow);
    _scroll.dispose();
    super.dispose();
  }

  /// Slides the row to where the song is, and lights its beat.
  void _follow() {
    final analysis = _analysis;
    if (!mounted || analysis == null || !_scroll.hasClients) return;
    final position = _player.position.value;
    final index = analysis.indexAt(position);
    if (index != _now) setState(() => _now = index);
    final target = _beatWidth * _beatsUntil(analysis, index, position);
    // The player tells its position ten times a second. In between, the row
    // glides at the same pace; anything further is a jump.
    if (_player.isPlaying && (target - _scroll.offset).abs() < _beatWidth) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 110),
        curve: Curves.linear,
      );
    } else {
      _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
    }
  }

  /// Beats up to [position], with the part of the one under way, [index].
  static double _beatsUntil(
    SongAnalysis analysis,
    int index,
    Duration position,
  ) {
    final beats = analysis.beats;
    if (index < 0) return 0;
    if (index + 1 >= beats.length) return index.toDouble();
    final start = beats[index].start;
    final length = beats[index + 1].start - start;
    return index + (position - start).inMicroseconds / length.inMicroseconds;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_player, SongAnalyser.instance]),
        builder: (context, _) {
          final song = _player.song;
          final analysis = _analysis;
          if (song == null || analysis == null) return const SizedBox.shrink();
          // Another song, or its chords just found: to where it already is.
          WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
          return SizedBox(
            height: widget.height,
            child: LayoutBuilder(
              builder: (context, constraints) =>
                  _buildBeats(song, analysis, constraints.maxWidth),
            ),
          );
        },
      );

  Widget _buildBeats(Song song, SongAnalysis analysis, double width) {
    const past = _beatWidth * _pastBeats;
    return ListView.builder(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      // Room for the first beat, and the last, to come to the same place.
      padding: EdgeInsets.only(
        left: past,
        right: (width - past - _beatWidth).clamp(0, double.infinity),
      ),
      // While it plays, the song moves the row.
      physics: _player.isPlaying ? const NeverScrollableScrollPhysics() : null,
      itemExtent: _beatWidth,
      itemCount: analysis.beats.length,
      itemBuilder: (_, index) => _Beat(
        analysis: analysis,
        index: index,
        semitones: song.semitones,
        isNow: index == _now,
        onTap: () => _player.seek(analysis.beats[index].start),
      ),
    );
  }
}

/// One beat: its chord where it begins, dimmer at each bar it goes on in.
class _Beat extends StatelessWidget {
  const _Beat({
    required this.analysis,
    required this.index,
    required this.semitones,
    required this.isNow,
    required this.onTap,
  });

  final SongAnalysis analysis;
  final int index;
  final int semitones;
  final bool isNow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final beat = analysis.beats[index];
    final isNew = index == 0 || analysis.beats[index - 1].chord != beat.chord;
    final name = isNew || beat.isBarStart || isNow
        ? beat.chord?.nameIn(analysis.key, semitones: semitones)
        : null;
    final color = isNow ? Colors.black : (isNew ? Colors.white : Colors.white38);
    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: isNow ? Colors.amber : (isNew ? Colors.white10 : null),
          border: Border(
            left: BorderSide(
              color: beat.isBarStart ? Colors.white60 : Colors.white12,
              width: beat.isBarStart ? 2 : 1,
            ),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            name ?? '·',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

/// Builds with the chord now sounding in the song open and the one that
/// follows, in the key it is played in; null where there is none.
class ChordsNow extends StatelessWidget {
  /// Creates a builder that follows [player].
  const ChordsNow({super.key, required this.player, required this.builder});

  final SongPlayer player;
  final Widget Function(BuildContext context, String? now, String? next)
      builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge(
          [player, player.position, SongAnalyser.instance],
        ),
        builder: (context, _) {
          final song = player.song;
          final analysis = SongAnalyser.instance.of(song);
          if (song == null || analysis == null) {
            return builder(context, null, null);
          }
          final index = analysis.indexAt(player.position.value);
          String? nameAt(int index) => index < 0
              ? null
              : analysis.beats[index].chord
                  ?.nameIn(analysis.key, semitones: song.semitones);
          return builder(
            context,
            nameAt(index),
            nameAt(analysis.nextChange(index)),
          );
        },
      );
}
