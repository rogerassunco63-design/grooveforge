import 'song_audio.dart';

/// Stands in where there is no native code, on the web.
class PlatformSongAudio implements SongAudio {
  @override
  bool get isSupported => false;
  @override
  int get sampleRate => 48000;
  @override
  Future<bool> pack(String source, String target) async => false;

  @override
  Future<bool> decode(
    String source,
    String target,
    int rate, {
    int channels = 2,
  }) async =>
      false;
  @override
  int open(List<String> paths, int rate) => -1;
  @override
  void close() {}
  @override
  void play() {}
  @override
  void pause() {}
  @override
  void seek(int frame) {}
  @override
  bool get isPlaying => false;
  @override
  bool get hasEnded => false;
  @override
  int get position => 0;
  @override
  void setVolume(double gain) {}
  @override
  void setTrack(int index, double left, double right) {}
  @override
  double takePeak(int index) => 0;
  @override
  void setStretch(double speed, int semitones) {}
  @override
  void setLoop(int start, int end) {}
}
