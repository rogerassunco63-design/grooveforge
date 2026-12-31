import 'dart:io';

import 'package:grooveforge/models/arranger_style.dart';
import 'package:grooveforge/models/held_chord.dart';
import 'package:grooveforge/services/arranger.dart';
import 'package:grooveforge/services/arranger_player.dart';
import 'package:grooveforge/services/drum_pattern_parser.dart';
import 'package:grooveforge/services/drum_pattern_registry.dart';

/// Registers the bundled rhythms [ids], as the app does at startup.
void registerRhythms(List<String> ids) {
  for (final id in ids) {
    final yaml = File('assets/drums/$id.gfdrum').readAsStringSync();
    DrumPatternRegistry.instance.register(
      DrumPatternParser.parse(yaml, id: id)!,
    );
  }
}

/// Remembers what the arranger asked the native engine for.
class FakeArrangerPlayer implements ArrangerPlayer {
  ArrangerStyle? style;
  HeldChord? chord;
  double? tempo;

  /// The sections asked for, each with its variation.
  final List<(int, int)> played = [];

  @override
  int section = -1;
  @override
  int waiting = -1;
  @override
  int position = 0;

  @override
  bool get isSupported => true;
  @override
  bool open() => true;
  @override
  void load(ArrangerStyle style) => this.style = style;
  @override
  void setSynth(int synth) {}
  @override
  void setTempo(double bpm) => tempo = bpm;
  @override
  void setChord(HeldChord chord) => this.chord = chord;
  @override
  void play(int section, int main) {
    played.add((section, main));
    this.section = section;
  }

  @override
  void stop() => section = -1;
}

/// A band that makes no sound.
class FakeBand implements BandSynth {
  final Map<int, BandSound> sounds = {};
  final Map<int, int> volumes = {};

  @override
  Future<int> loadBandSynth() async => 1;
  @override
  Future<void> setBandSound(int id, int channel, BandSound sound) async =>
      sounds[channel] = sound;
  @override
  void setBandVolume(int id, int channel, int volume) =>
      volumes[channel] = volume;
}
