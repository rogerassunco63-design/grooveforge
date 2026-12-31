import 'dart:io';

import 'package:grooveforge/models/arranger_style.dart';
import 'package:grooveforge/models/held_chord.dart';
import 'package:grooveforge/services/arranger.dart';
import 'package:grooveforge/services/arranger_library.dart';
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
  int? synth;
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
  void load(ArrangerStyle style, int synth) {
    this.style = style;
    this.synth = synth;
  }

  /// The percent each key was set to, by voice and key.
  final Map<(int, int), int> levels = {};

  @override
  void setKey(int voice, int key, int percent) =>
      levels[(voice, key)] = percent;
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

  /// The soundfonts loaded, by the id each was given.
  final Map<int, String?> loaded = {};
  int _last = 0;

  @override
  Future<int> loadBandSynth([String? path]) async {
    loaded[++_last] = path;
    return _last;
  }

  /// The keys struck to be heard.
  final List<int> struck = [];

  @override
  void strikeBand(int id, int channel, int key) => struck.add(key);
  @override
  Future<void> unloadBandSynth(int id) async => loaded.remove(id);
  @override
  Future<void> setBandSound(int id, int channel, BandSound sound) async =>
      sounds[channel] = sound;
  @override
  void setBandLevel(int id, int channel, {required int volume, int pan = 64}) =>
      volumes[channel] = volume;
}

/// A library that keeps its files in a folder deleted by the system.
ArrangerLibrary testLibrary() {
  final folder = Directory.systemTemp.createTempSync('arranger');
  return ArrangerLibrary(root: () async => folder);
}
