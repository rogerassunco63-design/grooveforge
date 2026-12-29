import 'dart:typed_data';

import 'package:grooveforge/services/audio_engine.dart';

/// Writes down the MIDI that reaches the channels in [riffMode], the one kind
/// of instrument a test can hear without the native synth.
class RecordingMidiSink implements RiffMidiSink {
  /// What arrived, in order: "on 0 60 90", "off 0 60", "cc 0 7 100".
  final events = <String>[];

  /// Returns what arrived since the last call.
  List<String> take() {
    final taken = [...events];
    events.clear();
    return taken;
  }

  @override
  void riffNoteOn(int channel, int note, int velocity) =>
      events.add('on $channel $note $velocity');

  @override
  void riffNoteOff(int channel, int note) => events.add('off $channel $note');

  @override
  void riffPitchBend(int channel, double bend) =>
      events.add('bend $channel $bend');

  @override
  void riffControlChange(int channel, int controller, int value) =>
      events.add('cc $channel $controller $value');

  @override
  void riffSetTuning(int channel, Float64List? centsOffsets) {}
}
