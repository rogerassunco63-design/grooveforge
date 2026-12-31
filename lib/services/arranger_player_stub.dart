import '../models/arranger_style.dart';
import '../models/held_chord.dart';
import 'arranger_player.dart';

/// Stands in where there is no native code, on the web.
class PlatformArrangerPlayer implements ArrangerPlayer {
  @override
  bool get isSupported => false;
  @override
  bool open() => false;
  @override
  void load(ArrangerStyle style, int synth) {}
  @override
  void setKey(int voice, int key, int percent) {}
  @override
  void setTempo(double bpm) {}
  @override
  void setChord(HeldChord chord) {}
  @override
  void play(int section, int main) {}
  @override
  void stop() {}
  @override
  int get section => -1;
  @override
  int get waiting => -1;
  @override
  int get position => 0;
}
