import 'dart:math';
import 'dart:typed_data';

import '../models/song_analysis.dart';

/// What the two networks answered about a song (`SongAnalyser.kt`), and what a
/// musician makes of it.
///
/// The networks judge each moment by itself, and waver. A song does not: its
/// beats are evenly spaced, its bars all have as many, and a chord stays until
/// the next bar more often than it changes within one. Of all the readings
/// that keep to that, the one the networks find most likely is taken.
class SongHearing {
  /// Creates a hearing from the answers of the networks.
  const SongHearing({
    required this.beats,
    required this.downbeats,
    required this.chords,
    required this.bass,
  });

  /// How likely a beat, and the first of a bar, is at each moment of a 50th of
  /// a second: log-odds, positive when more likely than not.
  final Float32List beats;
  final Float32List downbeats;

  /// Score of each of [_chordCount] chords in each of the chord network's
  /// columns, one column after the other.
  final Float32List chords;

  /// How strongly each of the twelve notes sounds in the bass, in each of the
  /// same columns.
  final Float32List bass;

  static const int _beatRate = 50;

  /// Chords the network knows: 14 for each root, then two for none.
  static const int _chordCount = 170;
  static const int _perRoot = 14;

  /// Columns of the chord network in ten seconds.
  static const double _columnRate = 10.8;

  /// Beats a song without a rhythm is given, a second.
  static const int _freeRate = 2;

  /// The network's fourteen chords on a root, in its order, by how they are
  /// written here. Sixths go with their triad: they are the same to play, and
  /// it often takes one for the other.
  static const List<ChordQuality> _qualities = [
    ChordQuality.minor,
    ChordQuality.major,
    ChordQuality.diminished,
    ChordQuality.augmented,
    ChordQuality.minor, // minor sixth
    ChordQuality.major, // sixth
    ChordQuality.minorSeventh,
    ChordQuality.minor, // minor with a major seventh
    ChordQuality.majorSeventh,
    ChordQuality.seventh,
    ChordQuality.diminished, // with its seventh
    ChordQuality.diminished, // half-diminished
    ChordQuality.suspendedSecond,
    ChordQuality.suspendedFourth,
  ];

  /// Chords told apart here, the last being none.
  static final int _symbolCount = 12 * ChordQuality.values.length + 1;

  /// Length of the song, in seconds.
  double get _length => beats.length / _beatRate;

  /// The beats of the song with their chords, and its key.
  SongAnalysis read() {
    if (beats.isEmpty) return SongAnalysis(beats: const [], key: findKey([]));
    final found = _findPeaks();
    final isFree = found.length < 8 || found.length < _length / 3;
    final times = isFree
        ? [for (var i = 0; i < _length * _freeRate; i++) i / _freeRate]
        : _fillGaps(found);
    final bars = isFree
        ? List.filled(times.length, (beats: 1, place: 1))
        : _countBars(times);
    final heard = _findBass(times, _findChords(times, bars));
    return SongAnalysis(
      beats: [
        for (final (index, time) in times.indexed)
          SongBeat(
            Duration(milliseconds: (time * 1000).round()),
            isBarStart: bars[index].place == 0,
            chord: heard[index],
          ),
      ],
      key: findKey(heard),
      tempo: isFree ? null : _tempoOf(times),
    );
  }

  // ─── Beats ────────────────────────────────────────────────────────────────

  /// Moments more likely a beat than not, and than any within 60 ms.
  List<double> _findPeaks() {
    final peaks = <int>[];
    for (var i = 0; i < beats.length; i++) {
      if (beats[i] <= 0 || beats[i] < _highest(beats, i)) continue;
      // Two moments as likely side by side are one beat.
      if (peaks.isEmpty || i - peaks.last > 1) peaks.add(i);
    }
    return [for (final peak in peaks) peak / _beatRate];
  }

  /// The highest of [values] within 60 ms of the moment [at].
  static double _highest(Float32List values, int at) {
    var highest = double.negativeInfinity;
    for (var i = max(0, at - 3); i <= min(values.length - 1, at + 3); i++) {
      highest = max(highest, values[i]);
    }
    return highest;
  }

  /// The usual time between two of [times].
  static double _usualGap(List<double> times) {
    final gaps = [
      for (var i = 1; i < times.length; i++) times[i] - times[i - 1],
    ]..sort();
    return gaps[gaps.length ~/ 2];
  }

  /// Counts on through the parts without a rhythm: before the band comes in,
  /// where it stops, and until the end of the song.
  List<double> _fillGaps(List<double> times) {
    final gap = _usualGap(times);
    final filled = <double>[];
    for (var t = times.first - gap; t > -gap * 0.3; t -= gap) {
      filled.insert(0, max(0, t));
    }
    filled.add(times.first);
    for (final time in times.skip(1)) {
      final last = filled.last;
      final missing = ((time - last) / gap).round() - 1;
      for (var i = 1; i <= missing; i++) {
        filled.add(last + (time - last) * i / (missing + 1));
      }
      filled.add(time);
    }
    for (var t = times.last + gap; t < _length - gap / 2; t += gap) {
      filled.add(t);
    }
    return filled;
  }

  /// Beats a minute, from the average of the usual gaps: the network's 50ths
  /// of a second are too coarse to go by any single one.
  static double _tempoOf(List<double> times) {
    final usual = _usualGap(times);
    var sum = 0.0;
    var count = 0;
    for (var i = 1; i < times.length; i++) {
      final gap = times[i] - times[i - 1];
      if ((gap / usual - 1).abs() > 0.2) continue;
      sum += gap;
      count++;
    }
    return 60 * count / sum;
  }

  // ─── Bars ─────────────────────────────────────────────────────────────────

  /// Every place a beat can have, in a bar of two, three or four.
  static const List<_Place> _places = [
    (beats: 2, place: 0), (beats: 2, place: 1), //
    (beats: 3, place: 0), (beats: 3, place: 1), (beats: 3, place: 2),
    (beats: 4, place: 0), (beats: 4, place: 1), (beats: 4, place: 2),
    (beats: 4, place: 3),
  ];

  /// How unlikely a bar cut short is, and one with other beats than the last.
  static const double _cutCost = 6;
  static const double _meterCost = 12;

  /// The place in its bar of each beat of [times].
  List<_Place> _countBars(List<double> times) {
    final scores = <Float64List>[];
    for (final time in times) {
      final at = min((time * _beatRate).round(), downbeats.length - 1);
      final chance = (1 / (1 + exp(-_highest(downbeats, at))))
          .clamp(0.001, 0.999);
      scores.add(Float64List.fromList([
        for (final place in _places)
          log(place.place == 0 ? chance : 1 - chance),
      ]));
    }
    final path = _likeliest(scores, (_, from, to) => _barCost(from, to));
    return [for (final state in path) _places[state]];
  }

  /// What going from the place [from] to [to], on the next beat, costs.
  static double _barCost(int from, int to) {
    final (:beats, :place) = _places[from];
    final next = _places[to];
    if (next.beats != beats) return next.place == 0 ? _meterCost : _never;
    if (next.place == (place + 1) % beats) return 0;
    return next.place == 0 ? _cutCost : _never;
  }

  // ─── Chords ───────────────────────────────────────────────────────────────

  /// How unlikely a new chord is at the start of a bar, in the middle of one
  /// of four, and on any other beat.
  static const double _barChange = 3;
  static const double _halfChange = 8;
  static const double _beatChange = 14;

  /// The chord of each beat of [times], whose places are [bars].
  List<SongChord?> _findChords(List<double> times, List<_Place> bars) {
    final columns = _readColumns();
    final scores = <Float64List>[
      for (var i = 0; i < times.length; i++)
        _sumBeat(
          columns,
          _symbolCount,
          times[i],
          i + 1 < times.length ? times[i + 1] : _length,
        ),
    ];
    final path = _likeliest(
      scores,
      (beat, from, to) => from == to ? 0 : _changeCost(bars[beat]),
    );
    return [for (final symbol in path) _chordOf(symbol)];
  }

  static double _changeCost(_Place place) => switch (place) {
        (beats: 1, place: _) => _halfChange, // No rhythm, so no bars.
        (beats: _, place: 0) => _barChange,
        (beats: 4, place: 2) => _halfChange,
        _ => _beatChange,
      };

  // ─── Bass ─────────────────────────────────────────────────────────────────

  /// How unlikely the bass is to move while the chord stays.
  static const double _bassMove = 2;

  /// The [chords] of the beats of [times], each with its lowest note.
  ///
  /// The root, unless another note is clearly stronger down there. Not just
  /// any: a third or a seventh leads to the next chord, while a fifth is what
  /// a bass player goes to and comes back from.
  List<SongChord?> _findBass(List<double> times, List<SongChord?> chords) {
    final columns = [
      for (var at = 0; at + 12 <= bass.length; at += 12)
        Float32List.sublistView(bass, at, at + 12),
    ];
    final scores = <Float64List>[
      for (var i = 0; i < times.length; i++)
        _scoreBass(
          _sumBeat(
            columns,
            12,
            times[i],
            i + 1 < times.length ? times[i + 1] : _length,
          ),
          chords[i],
        ),
    ];
    final path = _likeliest(
      scores,
      (beat, from, to) =>
          from == to || chords[beat] != chords[beat - 1] ? 0 : _bassMove,
    );
    return [
      for (final (index, chord) in chords.indexed)
        chord == null
            ? null
            : SongChord(chord.root, chord.quality, bass: path[index]),
    ];
  }

  /// How likely each note is to be the bass of [chord], given how strong each
  /// is there.
  static Float64List _scoreBass(Float64List strengths, SongChord? chord) {
    final scores = Float64List(12);
    if (chord == null) return scores;
    final total = strengths.reduce((a, b) => a + b) + 1e-9;
    for (var note = 0; note < 12; note++) {
      scores[note] = log(strengths[note] / total + 0.001) -
          _bassCost((note - chord.root) % 12, chord.quality);
    }
    return scores;
  }

  /// How unlikely a bass [interval] semitones above the root is.
  static double _bassCost(int interval, ChordQuality quality) =>
      switch (interval) {
        0 => 0,
        3 || 4 when quality.intervals.contains(interval) => 0.3,
        2 || 10 || 11 => 0.4,
        7 => 0.7,
        _ when quality.intervals.contains(interval) => 0.4,
        _ => 1.2,
      };

  // ─── Reading the columns ──────────────────────────────────────────────────

  /// The chord numbered [symbol], or null for none.
  static SongChord? _chordOf(int symbol) {
    if (symbol == _symbolCount - 1) return null;
    final kinds = ChordQuality.values.length;
    return SongChord(symbol ~/ kinds, ChordQuality.values[symbol % kinds]);
  }

  /// How likely each chord told apart here is in each column, as logarithms.
  List<Float64List> _readColumns() => [
        for (var at = 0; at + _chordCount <= chords.length; at += _chordCount)
          _readColumn(Float32List.sublistView(chords, at, at + _chordCount)),
      ];

  static Float64List _readColumn(Float32List scores) {
    final top = scores.reduce(max);
    final chances = Float64List(_symbolCount);
    var total = 0.0;
    for (var i = 0; i < _chordCount; i++) {
      final chance = exp(scores[i] - top);
      chances[_symbolOf(i)] += chance;
      total += chance;
    }
    for (var i = 0; i < _symbolCount; i++) {
      chances[i] = log(chances[i] / total + 1e-12);
    }
    return chances;
  }

  /// The number here of the network's chord [index].
  static int _symbolOf(int index) {
    final root = index ~/ _perRoot;
    if (root >= 12) return _symbolCount - 1;
    return root * ChordQuality.values.length +
        _qualities[index % _perRoot].index;
  }

  /// Adds up the columns, of [size] numbers each, from [start] to [end], in
  /// seconds.
  static Float64List _sumBeat(
    List<List<double>> columns,
    int size,
    double start,
    double end,
  ) {
    final sum = Float64List(size);
    final from = (start * _columnRate).round();
    final to = max(from + 1, (end * _columnRate).round());
    for (final column in columns.skip(from).take(to - from)) {
      for (var i = 0; i < sum.length; i++) {
        sum[i] += column[i];
      }
    }
    return sum;
  }

  // ─── Key ──────────────────────────────────────────────────────────────────

  /// How at home each note is above the tonic of a major and a minor key, by
  /// the listeners of Krumhansl and Kessler (1982).
  static const List<double> _majorProfile = [
    6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88, //
  ];
  static const List<double> _minorProfile = [
    6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17, //
  ];

  /// The key whose notes are most like those of [chords], one a beat.
  static SongKey findKey(List<SongChord?> chords) {
    final notes = List.filled(12, 0.0);
    for (final chord in chords.nonNulls) {
      for (final interval in chord.quality.intervals) {
        // The root is doubled by the bass.
        notes[(chord.root + interval) % 12] += interval == 0 ? 2 : 1;
      }
    }
    var best = const SongKey(0, isMinor: false);
    var highest = double.negativeInfinity;
    for (var tonic = 0; tonic < 12; tonic++) {
      for (final isMinor in const [false, true]) {
        final profile = isMinor ? _minorProfile : _majorProfile;
        final likeness = _likeness(notes, profile, tonic);
        if (likeness <= highest) continue;
        highest = likeness;
        best = SongKey(tonic, isMinor: isMinor);
      }
    }
    return best;
  }

  /// Correlation of [notes] with [profile] above [tonic], but for a factor
  /// common to all keys.
  static double _likeness(
    List<double> notes,
    List<double> profile,
    int tonic,
  ) {
    final average = profile.reduce((a, b) => a + b) / 12;
    var product = 0.0;
    var square = 0.0;
    for (var i = 0; i < 12; i++) {
      final distance = profile[i] - average;
      product += notes[(tonic + i) % 12] * distance;
      square += distance * distance;
    }
    return product / sqrt(square);
  }

  // ─── The likeliest reading ────────────────────────────────────────────────

  /// Cost of what cannot be.
  static const double _never = 1e9;

  /// The state of each step for which the sum of [scores], less the [cost] of
  /// each move, is highest (the Viterbi algorithm).
  static List<int> _likeliest(
    List<Float64List> scores,
    double Function(int step, int from, int to) cost,
  ) {
    var best = scores.first;
    final origins = <Uint8List>[];
    for (var step = 1; step < scores.length; step++) {
      final next = Float64List(best.length);
      final origin = Uint8List(best.length);
      for (var to = 0; to < best.length; to++) {
        next[to] = double.negativeInfinity;
        for (var from = 0; from < best.length; from++) {
          final score = best[from] - cost(step, from, to);
          if (score <= next[to]) continue;
          next[to] = score;
          origin[to] = from;
        }
        next[to] += scores[step][to];
      }
      origins.add(origin);
      best = next;
    }
    final path = [best.indexOf(best.reduce(max))];
    for (final origin in origins.reversed) {
      path.add(origin[path.last]);
    }
    return path.reversed.toList();
  }
}

/// The place of a beat in a bar of so many.
typedef _Place = ({int beats, int place});
