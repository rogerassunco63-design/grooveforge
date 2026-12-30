import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../models/song.dart';
import '../../models/song_analysis.dart';
import '../../services/song_analyser.dart';
import '../../services/song_player.dart';

/// The chords of the song now open: the one that sounds, then a square for
/// each beat to come, sliding by. A chord is named where it begins; the
/// squares over which it goes on are empty. A touch on one plays from there.
///
/// Nothing at all for a song that was not listened to yet.
class ChordRow extends StatefulWidget {
  /// Creates the row of [player], [height] tall.
  const ChordRow({
    super.key,
    required this.player,
    this.height = 56,
    this.showsNow = true,
  });

  final SongPlayer player;
  final double height;

  /// Whether the chord that sounds stands at the start of the row.
  final bool showsNow;

  @override
  State<ChordRow> createState() => _ChordRowState();
}

class _ChordRowState extends State<ChordRow>
    with SingleTickerProviderStateMixin {
  static const double _beatWidth = 54;

  /// Longest the row slides on without news of the song.
  static const Duration _longestGuess = Duration(milliseconds: 250);

  final ScrollController _scroll = ScrollController();

  /// Slides the row at every frame while the song plays. Not an animation of
  /// the scroll itself: a row being scrolled takes no touch.
  late final Ticker _ticker = createTicker((_) => _slide());

  /// Time since the player last told where the song is.
  final Stopwatch _sinceTold = Stopwatch()..start();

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
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Goes to where the song is said to be.
  void _follow() {
    _sinceTold.reset();
    _slide();
  }

  /// Where the song is by now: it is told ten times a second only.
  Duration get _position {
    final told = _player.position.value;
    if (!_player.isPlaying) return told;
    final since = _sinceTold.elapsed;
    final guess = since < _longestGuess ? since : _longestGuess;
    return told + guess * (_player.song?.speed ?? 1);
  }

  /// Brings the row to where the song is.
  void _slide() {
    final analysis = _analysis;
    if (!mounted || analysis == null || !_scroll.hasClients) return;
    final position = _position;
    final index = analysis.indexAt(position);
    if (index != _now) setState(() => _now = index);
    final target = _beatWidth * _beatsUntil(analysis, index, position);
    _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
  }

  /// Slides on its own only while there is something to follow.
  void _catchUp() {
    if (!mounted) return;
    if (_player.isPlaying != _ticker.isActive) {
      _player.isPlaying ? _ticker.start() : _ticker.stop();
    }
    _slide();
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
          WidgetsBinding.instance.addPostFrameCallback((_) => _catchUp());
          return SizedBox(
            height: widget.height,
            child: Row(
              children: [
                if (widget.showsNow) _NowSquare(player: _player),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) =>
                        _buildBeats(song, analysis, constraints.maxWidth),
                  ),
                ),
              ],
            ),
          );
        },
      );

  Widget _buildBeats(Song song, SongAnalysis analysis, double width) =>
      ListView.builder(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        // Room for the last beat to come to the start.
        padding: EdgeInsets.only(
          right: (width - _beatWidth).clamp(0, double.infinity),
        ),
        // While it plays, the song moves the row.
        physics:
            _player.isPlaying ? const NeverScrollableScrollPhysics() : null,
        itemExtent: _beatWidth,
        itemCount: analysis.beats.length,
        itemBuilder: (_, index) => _Beat(
          name: _nameAt(song, analysis, index),
          isBarStart: analysis.beats[index].isBarStart,
          onTap: () => _player.seek(analysis.beats[index].start),
        ),
      );

  /// The chord that begins on the beat [index], or null for one that goes on
  /// or that is already heard.
  String? _nameAt(Song song, SongAnalysis analysis, int index) {
    final level = SongAnalyser.instance.level;
    if (index <= _now || !analysis.isChange(index, level)) return null;
    return analysis
        .chordAt(index, level)
        ?.nameIn(analysis.key, semitones: song.semitones);
  }
}

/// A chord's name on one line, as large as fits.
class _ChordName extends StatelessWidget {
  const _ChordName(this.name, {required this.size, required this.color});

  final String name;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            name,
            style: TextStyle(
              fontSize: size,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ),
      );
}

/// The chord that sounds; a touch plays it again from its start.
class _NowSquare extends StatelessWidget {
  const _NowSquare({required this.player});

  final SongPlayer player;

  @override
  Widget build(BuildContext context) => ChordsNow(
        player: player,
        builder: (context, chords) => Material(
          color: Colors.amber,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: chords.start == null ? null : () => player.seek(chords.start!),
            child: Container(
              width: 76,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _ChordName(
                chords.now ?? '–',
                size: 28,
                color: Colors.black,
              ),
            ),
          ),
        ),
      );
}

/// One beat to come, with the [name] of the chord that begins on it, if any.
class _Beat extends StatelessWidget {
  const _Beat({
    required this.name,
    required this.isBarStart,
    required this.onTap,
  });

  final String? name;
  final bool isBarStart;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = this.name;
    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: name == null
              ? Colors.white.withValues(alpha: 0.05)
              : Colors.white24,
          border: Border(
            left: BorderSide(
              color: isBarStart ? Colors.cyan : Colors.black,
              width: isBarStart ? 2 : 1,
            ),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: name == null
            ? null
            : _ChordName(name, size: 21, color: Colors.white),
      ),
    );
  }
}

/// The chord that sounds and the one that follows, by their names in the key
/// played, and where each begins; null where there is none.
typedef ChordMoment = ({
  String? now,
  Duration? start,
  String? next,
  Duration? nextStart,
});

/// Builds again whenever the song open comes to another chord.
class ChordsNow extends StatelessWidget {
  /// Creates a builder that follows [player].
  const ChordsNow({super.key, required this.player, required this.builder});

  final SongPlayer player;
  final Widget Function(BuildContext context, ChordMoment chords) builder;

  static const ChordMoment _none =
      (now: null, start: null, next: null, nextStart: null);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge(
          [player, player.position, SongAnalyser.instance],
        ),
        builder: (context, _) => builder(context, _find()),
      );

  ChordMoment _find() {
    final song = player.song;
    final analysis = SongAnalyser.instance.of(song);
    if (song == null || analysis == null) return _none;
    final level = SongAnalyser.instance.level;
    String? nameAt(int index) => analysis
        .chordAt(index, level)
        ?.nameIn(analysis.key, semitones: song.semitones);

    final now = analysis.indexAt(player.position.value);
    var start = now;
    while (start > 0 && !analysis.isChange(start, level)) {
      start--;
    }
    final next = analysis.nextChange(now, level);
    return (
      now: nameAt(now),
      start: start < 0 ? null : analysis.beats[start].start,
      next: nameAt(next),
      nextStart: next < 0 ? null : analysis.beats[next].start,
    );
  }
}
