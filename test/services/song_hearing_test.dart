// Tests for reading the answers of the networks: made up, and those they gave
// for the start of a waltz whose chords are known.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:grooveforge/models/song_analysis.dart';
import 'package:grooveforge/services/song_hearing.dart';

import '../support/fake_song_analysis.dart';

/// The chord at the start of each bar of [analysis].
List<String?> barsOf(SongAnalysis analysis) => [
      for (final beat in analysis.beats)
        if (beat.isBarStart) beat.chord?.nameIn(analysis.key),
    ];

/// The answers kept in fixtures/waltz_hearing.gz: 256ths, with the number of
/// moments first.
SongHearing _waltz() {
  final bytes = Uint8List.fromList(
    gzip.decode(File('test/fixtures/waltz_hearing.gz').readAsBytesSync()),
  );
  final values = bytes.buffer.asInt16List();
  final moments = values.first;
  Float32List part(int start, int end) => Float32List.fromList(
        [for (final value in values.getRange(start, end)) value / 256],
      );
  return SongHearing(
    beats: part(1, moments + 1),
    downbeats: part(moments + 1, moments * 2 + 1),
    chords: part(moments * 2 + 1, values.length),
    bass: Float32List(0),
  );
}

void main() {
  test('a real answer gives the chords that were played', () {
    final analysis = _waltz().read();
    expect(analysis.tempo, closeTo(96, 1));
    expect(analysis.key.name, 'F');
    expect(
      barsOf(analysis).take(10).map((name) => name!.replaceAll('7', '')),
      ['F', 'C', 'F', 'Bb', 'F', 'C', 'F', 'F', 'F', 'C'],
    );
    final starts = analysis.beats.where((beat) => beat.isBarStart).toList();
    for (var bar = 0; bar < 10; bar++) {
      expect(starts[bar].start.inMilliseconds, closeTo(bar * 1875, 60));
    }
  });

  test('chords change with the bars', () {
    final analysis =
        hearingOf(const [(9, 0), (2, 0), (4, 9), (9, 0)], seconds: 60).read();
    expect(barsOf(analysis).take(5), ['Am', 'Dm', 'E7', 'Am', 'Am']);
    expect(analysis.key.name, 'Am');
    expect(analysis.tempo, closeTo(100, 0.1));
    expect(analysis.beats, hasLength(100));
  });

  test('bars of three are counted as such', () {
    final analysis =
        hearingOf(const [(7, 1), (2, 1)], seconds: 60, beatsPerBar: 3).read();
    final places = [for (final beat in analysis.beats) beat.isBarStart];
    expect(places.take(7), [true, false, false, true, false, false, true]);
  });

  test('beats go on where the rhythm stops', () {
    final hearing = hearingOf(const [(0, 1), (5, 1)], seconds: 60);
    hearing.beats
      ..fillRange(0, 400, -8)
      ..fillRange(1210, 1600, -8)
      ..fillRange(2800, 3000, -8);
    final analysis = hearing.read();
    expect(analysis.beats, hasLength(100));
    for (final (index, beat) in analysis.beats.indexed) {
      expect(beat.start.inMilliseconds, closeTo(index * 600, 25));
    }
  });

  test('a song without a rhythm still has its chords', () {
    final hearing = hearingOf(const [(0, 1), (5, 1)], seconds: 60);
    hearing.beats.fillRange(0, hearing.beats.length, -8);
    final analysis = hearing.read();
    expect(analysis.tempo, isNull);
    expect(barsOf(analysis), isEmpty);
    expect(analysis.beats[2].chord, const SongChord(0, ChordQuality.major));
    expect(analysis.beats[7].chord, const SongChord(5, ChordQuality.major));
  });

  test('nothing is found in an empty song', () {
    final empty = SongHearing(
      beats: Float32List(0),
      downbeats: Float32List(0),
      chords: Float32List(0),
      bass: Float32List(0),
    );
    expect(empty.read().beats, isEmpty);
    expect(empty.read().indexAt(Duration.zero), -1);
  });

  test('the bass is told where it is not the root', () {
    // C, G/B, Am, Am/G: a bass that walks down, the last under one chord.
    final analysis = hearingOf(
      const [(0, 1), (7, 1), (9, 0), (9, 0)],
      bass: const {1: 11, 3: 7},
      seconds: 60,
    ).read();
    expect(barsOf(analysis).take(5), ['C', 'G/B', 'Am', 'Am/G', 'C']);

    // Without it, the last two are one.
    expect(analysis.nextChange(8, ChordLevel.advanced), 12);
    expect(analysis.nextChange(8, ChordLevel.intermediate), 16);
    expect(analysis.isChange(12, ChordLevel.basic), isFalse);
  });

  test('a bass that only passes by a fifth stays on the root', () {
    final hearing = hearingOf(const [(7, 1)], seconds: 60);
    // On every second beat, a D as strong as the G on the others.
    for (var column = 0; column * 12 < hearing.bass.length; column++) {
      if ((column + 0.5) / 10.8 ~/ 0.6 % 2 == 0) continue;
      hearing.bass
        ..[column * 12 + 7] = 0.4
        ..[column * 12 + 2] = 1;
    }
    expect(barsOf(hearing.read()).toSet(), {'G'});
  });

  test('a level shows as much of a chord as it says', () {
    const key = SongKey(0, isMinor: false);
    const chord = SongChord(9, ChordQuality.minorSeventh, bass: 7);
    expect(
      [for (final level in ChordLevel.values) chord.at(level).nameIn(key)],
      ['Am', 'Am7', 'Am7/G'],
    );
    const dim = SongChord(11, ChordQuality.diminished);
    expect(dim.at(ChordLevel.basic).nameIn(key), 'Bm');
    const sus = SongChord(7, ChordQuality.suspendedFourth);
    expect(sus.at(ChordLevel.basic).nameIn(key), 'G');
  });

  test('notes are spelled as in the key', () {
    String spell(int tonic, int note, {bool isMinor = false}) =>
        SongKey(tonic, isMinor: isMinor).noteName(note);
    expect(spell(4, 8), 'G#'); // E major
    expect(spell(5, 10), 'Bb'); // F major
    expect(spell(0, 10), 'Bb'); // C major, borrowed
    expect(spell(0, 6), 'F#');
    expect(spell(3, 8), 'Ab'); // E flat major
    expect(spell(9, 8, isMinor: true), 'G#'); // A minor's leading note
    expect(spell(7, 3, isMinor: true), 'Eb'); // G minor
    expect(const SongKey(0, isMinor: false).transposed(-3).name, 'A');
    expect(
      const SongChord(9, ChordQuality.minorSeventh)
          .nameIn(const SongKey(0, isMinor: false), semitones: 4),
      'C#m7',
    );
  });

  test('an analysis survives being saved', () {
    final analysis = hearingOf(const [(9, 0), (4, 9)], seconds: 20).read();
    final back = SongAnalysis.fromJson(analysis.toJson());
    expect(back.toJson(), analysis.toJson());
    expect(back.indexAt(const Duration(milliseconds: 599)), 0);
    expect(back.indexAt(const Duration(milliseconds: 600)), 1);
    const level = ChordLevel.advanced;
    expect(back.nextChange(0, level), 4);
    expect(back.nextChange(-1, level), 0);
    expect(back.nextChange(back.beats.length - 1, level), -1);
  });
}
