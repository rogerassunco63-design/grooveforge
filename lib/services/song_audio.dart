import 'song_audio_native.dart'
    if (dart.library.js_interop) 'song_audio_stub.dart' as platform;

/// The native song engine (`native_audio/gf_player.h`), as the player drives
/// it. An interface, so that tests can do without the native library.
///
/// Positions are frames of the output's own rate, [sampleRate].
abstract interface class SongAudio {
  /// The engine of this platform.
  factory SongAudio() = platform.PlatformSongAudio;

  /// Whether songs can be played here.
  bool get isSupported;

  /// Opens the sound output if needed and returns its rate.
  int get sampleRate;

  /// Converts the music file [source] into a WAV at [rate], of 1 or 2
  /// [channels], away from the interface. Returns whether it could be read.
  Future<bool> decode(
    String source,
    String target,
    int rate, {
    int channels = 2,
  });

  /// Packs the WAV [source] into [target], a [packedExtension] file, which
  /// [open] and [decode] read as well: a tenth of the size. Returns whether it
  /// could.
  Future<bool> pack(String source, String target);

  /// Extension of the files [pack] makes.
  static const String packedExtension = '.gfo';

  /// Opens the WAV or packed files at [paths] as the tracks of one song.
  /// Returns its length in frames, or a negative number.
  int open(List<String> paths, int rate);
  void close();
  void play();
  void pause();
  void seek(int frame);

  bool get isPlaying;
  bool get hasEnded;
  int get position;

  /// Level of the song, 1 as recorded.
  void setVolume(double gain);

  /// Level of the track [index] on each side, 1 as recorded.
  void setTrack(int index, double left, double right);

  /// The loudest moment of the track [index] since the last call, 1 at most
  /// as recorded.
  double takePeak(int index);

  /// Speed and transposition, each without the other.
  void setStretch(double speed, int semitones);

  /// Repeats from [start] to [end], or not when both are 0.
  void setLoop(int start, int end);
}
