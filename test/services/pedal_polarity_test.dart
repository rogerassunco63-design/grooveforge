// Tests for turning a controller's sustain pedal round.

import 'package:flutter_test/flutter_test.dart';

import 'package:grooveforge/services/midi_service.dart';

void main() {
  test('only the sustain pedal is concerned', () {
    expect(MidiService.isPedal([0xB3, 64, 127]), isTrue);
    expect(MidiService.isPedal([0xB3, 1, 127]), isFalse);
    expect(MidiService.isPedal([0x90, 64, 127]), isFalse);
    expect(MidiService.isPedal([0xD0, 64]), isFalse);
  });

  test('down becomes up, and half stays about half', () {
    expect(MidiService.invertPedal([0xB3, 64, 127]), [0xB3, 64, 0]);
    expect(MidiService.invertPedal([0xB3, 64, 0]), [0xB3, 64, 127]);
    expect(MidiService.invertPedal([0xB3, 64, 60]), [0xB3, 64, 67]);
  });
}
