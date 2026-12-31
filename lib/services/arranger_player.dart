import '../models/arranger_style.dart';
import '../models/held_chord.dart';
import 'arranger_player_native.dart'
    if (dart.library.js_interop) 'arranger_player_stub.dart' as platform;

/// The native arranger (`native_audio/gf_arranger.h`), which plays a style in
/// time with the sound. An interface, so that tests can do without the native
/// library.
abstract interface class ArrangerPlayer {
  /// The arranger of this platform.
  factory ArrangerPlayer() = platform.PlatformArrangerPlayer;

  /// Whether styles can be played here.
  bool get isSupported;

  /// Gets the arranger ready. Returns whether it is.
  bool open();

  /// Hands [style] over, to play on the instrument [synth], each voice on the
  /// channel of its number. While one plays, it goes on to the end of its bar.
  void load(ArrangerStyle style, int synth);

  /// Has [key] of the voice [voice] of the style loaded last play at [percent]
  /// of its written velocity.
  void setKey(int voice, int key, int percent);

  /// Quarter notes per minute.
  void setTempo(double bpm);

  /// The chord to follow.
  void setChord(HeldChord chord);

  /// Starts with [section], or goes on to it, then to variation [main].
  void play(int section, int main);

  /// Stops at once.
  void stop();

  /// The section playing, or -1.
  int get section;

  /// The section about to follow, or -1.
  int get waiting;

  /// Ticks since the start of the section.
  int get position;
}
