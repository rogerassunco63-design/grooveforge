import 'dart:typed_data';

import 'package:grooveforge/services/song_analysis_engine.dart';
import 'package:grooveforge/services/song_hearing.dart';

/// What the networks would answer, quite sure of themselves, for a song at 100
/// beats a minute whose bars of [beatsPerBar] have the [chords] in turn: each
/// the root and the number of the network's kind of chord (0 minor, 1 major,
/// 9 seventh…).
SongHearing hearingOf(
  List<(int, int)> chords, {
  double seconds = 200,
  int beatsPerBar = 4,
}) {
  final moments = (seconds * 50).round();
  final beats = Float32List(moments)..fillRange(0, moments, -8);
  final downbeats = Float32List(moments)..fillRange(0, moments, -8);
  for (var beat = 0; beat * 30 < moments; beat++) {
    beats[beat * 30] = 5;
    if (beat % beatsPerBar == 0) downbeats[beat * 30] = 4;
  }
  // Whole blocks of ten seconds, the last of which goes on after the song.
  final columns = (seconds / 10).ceil() * 108;
  final scores = Float32List(columns * 170);
  for (var column = 0; column < columns; column++) {
    // The middle of the column decides, in beats of 0.6 seconds.
    final beat = (column + 0.5) / 10.8 / 0.6;
    final (root, kind) = chords[beat ~/ beatsPerBar % chords.length];
    scores[column * 170 + root * 14 + kind] = 6;
  }
  return SongHearing(beats: beats, downbeats: downbeats, chords: scores);
}

/// Hears C, G, Am and F in every song, for tests.
class FakeSongAnalysisEngine extends SongAnalysisEngine {
  /// Thrown instead of listening, if set.
  Exception? error;

  /// How many songs it listened to.
  int count = 0;

  @override
  bool get isSupported => true;

  @override
  Future<SongHearing> listen({
    required String beats,
    required String chords,
    required String song,
  }) async {
    if (error case final error?) throw error;
    count++;
    return hearingOf(const [(0, 1), (7, 1), (9, 0), (5, 1)]);
  }
}
