import 'dart:io';

import 'package:grooveforge/services/song_audio.dart';

/// A song engine for tests: remembers what it was told, and is moved by hand.
class FakeSongAudio implements SongAudio {
  /// Length given to every song, in frames.
  int length = 48000 * 200;

  /// Files that cannot be read, by the end of their name.
  String? unreadable;

  /// What it was told, in order.
  final List<String> calls = [];

  /// Songs converted, by path.
  final List<String> decoded = [];

  @override
  bool get isSupported => true;
  @override
  int sampleRate = 48000;

  @override
  bool isPlaying = false;
  @override
  bool hasEnded = false;
  @override
  int position = 0;

  @override
  Future<bool> decode(
    String source,
    String target,
    int rate, {
    int channels = 2,
  }) async {
    if (unreadable != null && source.endsWith(unreadable!)) return false;
    decoded.add(source);
    await File(target).writeAsString('wav');
    return true;
  }

  /// Files packed, by path.
  final List<String> packed = [];

  @override
  Future<bool> pack(String source, String target) async {
    packed.add(source);
    await File(target).writeAsString('packed');
    return true;
  }

  @override
  int open(List<String> paths, int rate) {
    calls.add('open ${paths.length}');
    position = 0;
    hasEnded = false;
    return length;
  }

  @override
  void close() => calls.add('close');
  @override
  void play() {
    isPlaying = true;
    hasEnded = false;
  }

  @override
  void pause() => isPlaying = false;

  @override
  void seek(int frame) {
    calls.add('seek $frame');
    position = frame;
    hasEnded = false;
  }

  @override
  void setVolume(double gain) => calls.add('volume ${gain.toStringAsFixed(2)}');

  /// Level of each track, left and right.
  final Map<int, (double, double)> tracks = {};

  @override
  void setTrack(int index, double left, double right) =>
      tracks[index] = (left, right);
  @override
  double takePeak(int index) => isPlaying ? 0.1 + index * 0.12 : 0;
  @override
  void setStretch(double speed, int semitones) =>
      calls.add('stretch ${speed.toStringAsFixed(2)} $semitones');
  @override
  void setLoop(int start, int end) => calls.add('loop $start $end');
}
