// Tests for the mixer: what each part's settings send to the synth, which
// keys sound, and that no note is left hanging when settings change under a
// held key.

import 'package:flutter_test/flutter_test.dart';

import 'package:grooveforge/constants/soundfont_sentinels.dart';
import 'package:grooveforge/models/audio_port_id.dart';
import 'package:grooveforge/models/grooveforge_keyboard_plugin.dart';
import 'package:grooveforge/models/keyboard_mix.dart';
import 'package:grooveforge/models/mixer_scene.dart';
import 'package:grooveforge/services/audio_engine.dart';
import 'package:grooveforge/services/audio_graph.dart';
import 'package:grooveforge/services/keyboard_mixer.dart';
import 'package:grooveforge/services/rack_state.dart';
import 'package:grooveforge/services/transport_engine.dart';

import '../support/recording_midi_sink.dart';

/// A soundfont path the engine believes is loaded.
const _sf = '/data/soundfonts/default.sf2';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AudioEngine engine;
  late AudioGraph graph;
  late RackState rack;
  late KeyboardMixer mixer;
  late RecordingMidiSink sink;

  /// Adds a keyboard on [channel] (1-based) whose notes reach [sink].
  GrooveForgeKeyboardPlugin addKeyboard(
    String id,
    int channel, [
    KeyboardMix mix = const KeyboardMix(),
  ]) {
    final keyboard = GrooveForgeKeyboardPlugin(
      id: id,
      midiChannel: channel,
      soundfontPath: _sf,
    );
    rack.addPlugin(keyboard);
    engine.channels[channel - 1].soundfontPath = riffMode;
    mixer.update(id, (_) => mix);
    return keyboard;
  }

  /// Plays or releases [key] on [source] as the rack does for a controller.
  void press(GrooveForgeKeyboardPlugin source, int key) {
    mixer.layerNoteOn(source, key, 90);
    engine.playNote(channel: source.midiChannel - 1, key: key, velocity: 90);
  }

  void release(GrooveForgeKeyboardPlugin source, int key) {
    mixer.layerNoteOff(source, key);
    engine.stopNote(channel: source.midiChannel - 1, key: key);
  }

  setUp(() {
    engine = AudioEngine()..loadedSoundfonts.add(_sf);
    graph = AudioGraph();
    rack = RackState(engine, TransportEngine(), graph);
    mixer = rack.mixer;
    engine.riffSink = sink = RecordingMidiSink();
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    rack.dispose();
  });

  group('levels', () {
    test('an untouched rack sends the synth nothing', () {
      addKeyboard('piano', 1);
      expect(sink.take(), isEmpty);
    });

    test('a fader and a pan go out once, as control changes', () {
      addKeyboard('piano', 1);
      mixer.update('piano', (m) => m.copyWith(volume: 80, pan: 20));
      expect(sink.take(), ['cc 0 7 80', 'cc 0 10 20']);
      mixer.update('piano', (m) => m.copyWith(volume: 80));
      expect(sink.take(), isEmpty);
    });

    test('mute silences the part and gives its level back', () {
      addKeyboard('piano', 1, const KeyboardMix(volume: 80));
      sink.take();
      mixer.update('piano', (m) => m.copyWith(muted: true));
      mixer.update('piano', (m) => m.copyWith(muted: false));
      expect(sink.take(), ['cc 0 7 0', 'cc 0 7 80']);
    });

    test('solo silences the others, not itself', () {
      addKeyboard('piano', 1);
      addKeyboard('pad', 2);
      sink.take();
      mixer.update('pad', (m) => m.copyWith(solo: true));
      expect(sink.take(), ['cc 0 7 0']);
      mixer.update('pad', (m) => m.copyWith(solo: false));
      expect(sink.take(), ['cc 0 7 100']);
    });

    test("a controller's volume knob moves the fader", () {
      final piano = addKeyboard('piano', 1);
      engine.setControlChange(channel: 0, controller: 7, value: 33);
      expect(piano.mix.volume, 33);
      expect(sink.take(), ['cc 0 7 33']);
      // Sustain is not the mixer's business.
      engine.setControlChange(channel: 0, controller: 64, value: 127);
      expect(sink.take(), ['cc 0 64 127']);
    });

    test('a removed part leaves its channel at the normal level', () {
      addKeyboard('piano', 1, const KeyboardMix(volume: 10, lowKey: 60));
      sink.take();
      rack.removePlugin('piano');
      expect(sink.take(), ['cc 0 7 100']);
      engine.playNote(channel: 0, key: 40, velocity: 90);
      expect(sink.take(), ['on 0 40 90']);
    });
  });

  group('keys', () {
    test('a part answers its own range only, both ends included', () {
      final bass = addKeyboard(
        'bass',
        1,
        const KeyboardMix(lowKey: 36, highKey: 59),
      );
      for (final key in [35, 36, 59, 60]) {
        press(bass, key);
        release(bass, key);
      }
      expect(sink.take(), ['on 0 36 90', 'off 0 36', 'on 0 59 90', 'off 0 59']);
    });

    test('an end of the keys never crosses the other', () {
      const split = KeyboardMix(lowKey: 40, highKey: 60);
      expect(split.withLowKey(70).highKey, 127);
      expect(split.withHighKey(30).lowKey, 0);
      // The ends of a piano stand for every key beyond.
      expect(split.withLowKey(21).withHighKey(108).hasFullRange, isTrue);
      expect(const KeyboardMix().shownLowKey, 21);
      expect(const KeyboardMix().shownHighKey, 108);
    });

    test('transposition is undone at release, even if changed meanwhile', () {
      final part = addKeyboard('part', 1, const KeyboardMix(transpose: 12));
      press(part, 60);
      mixer.update('part', (m) => m.copyWith(transpose: 0));
      release(part, 60);
      expect(sink.take(), ['on 0 72 90', 'off 0 72']);
    });

    test('narrowing the range does not leave a held note hanging', () {
      final part = addKeyboard('part', 1);
      press(part, 40);
      mixer.update('part', (m) => m.copyWith(lowKey: 60));
      release(part, 40);
      expect(sink.take(), ['on 0 40 90', 'off 0 40']);
    });

    test('a loop replays its pitches as they were recorded', () {
      addKeyboard('part', 1, const KeyboardMix(lowKey: 60, transpose: 12));
      engine.playNote(channel: 0, key: 40, velocity: 90, snap: false);
      expect(sink.take(), ['on 0 40 90']);
    });
  });

  group('layers', () {
    const layered = KeyboardMix(layered: true);

    test('layered parts sound together, the others stay out', () {
      final piano = addKeyboard('piano', 1, layered);
      addKeyboard('pad', 2, layered);
      addKeyboard('brass', 3);
      press(piano, 60);
      release(piano, 60);
      expect(sink.take(), ['on 1 60 90', 'on 0 60 90', 'off 1 60', 'off 0 60']);
    });

    test('with the first sound off, its keyboard plays the others', () {
      final piano = addKeyboard('piano', 1);
      addKeyboard('pad', 2, layered);
      addKeyboard('strings', 3, layered);
      press(piano, 60);
      release(piano, 60);
      expect(sink.take(), ['on 1 60 90', 'on 2 60 90', 'off 1 60', 'off 2 60']);
    });

    test('with every sound off, the first one plays alone', () {
      final piano = addKeyboard('piano', 1);
      addKeyboard('pad', 2);
      press(piano, 60);
      expect(sink.take(), ['on 0 60 90']);
    });

    test('another sound that is off answers its own channel alone', () {
      addKeyboard('piano', 1, layered);
      final brass = addKeyboard('brass', 2);
      press(brass, 60);
      expect(sink.take(), ['on 1 60 90']);
    });

    test('switching the first sound off under a held key releases it', () {
      final piano = addKeyboard('piano', 1, layered);
      addKeyboard('pad', 2, layered);
      press(piano, 60);
      sink.take();
      mixer.update('piano', (m) => m.copyWith(layered: false));
      expect(sink.take(), ['cc 0 64 0', 'cc 0 123 0']);
      release(piano, 60);
      expect(sink.take(), ['off 1 60', 'off 0 60']);
    });

    test('a sound switched off lets go of what it was holding', () {
      addKeyboard('piano', 1, layered);
      addKeyboard('strings', 2, layered);
      sink.take();
      mixer.update('strings', (m) => m.copyWith(layered: false));
      expect(sink.take(), containsAllInOrder(['cc 1 64 0', 'cc 1 123 0']));

      // Given to one keyboard, it no longer hears the others either.
      mixer.assignController('piano', 'Korg');
      expect(sink.take(), containsAllInOrder(['cc 0 64 0', 'cc 0 123 0']));

      // Its fader is another matter: nothing is cut.
      mixer.update('piano', (m) => m.copyWith(volume: 50));
      expect(sink.take(), isNot(contains('cc 0 123 0')));
    });

    test('with the first sound removed, the others answer its channel', () {
      addKeyboard('piano', 1, layered);
      addKeyboard('pad', 2, layered);
      expect(mixer.isUnclaimed(0), isFalse);
      rack.removePlugin('piano');
      expect(mixer.isUnclaimed(0), isTrue);
      sink.take();
      mixer
        ..playUnclaimed(0, 0x90, 60, 90)
        ..playUnclaimed(0, 0x90, 60, 0);
      // What the engine does with the raw message on the empty channel.
      engine.playNote(channel: 0, key: 60, velocity: 90);
      expect(sink.take(), ['on 1 60 90', 'off 1 60']);
    });

    test('each controller plays the parts given to it', () {
      addKeyboard('piano', 1, layered);
      addKeyboard('pad', 2, layered);
      addKeyboard('both', 3, layered);
      expect(mixer.channelsFor('Korg', 0x90, 60, 90), isNull);
      mixer
        ..assignController('piano', 'Korg')
        ..assignController('pad', 'SMK');
      expect(mixer.channelsFor('Korg', 0x90, 60, 90), [0, 2]);
      expect(mixer.channelsFor('SMK', 0x90, 60, 90), [1, 2]);
      // Sustain follows the notes; a level knob moves one fader.
      expect(mixer.channelsFor('SMK', 0xB0, 64, 127), [1, 2]);
      expect(mixer.channelsFor('SMK', 0xB0, 7, 127), [1]);
      // The same key on both: each release stops its own.
      expect(mixer.channelsFor('Korg', 0x80, 60, 0), [0, 2]);
      expect(mixer.channelsFor('SMK', 0x90, 60, 0), [1, 2]);
    });

    test('a key held while its part changes controller is released', () {
      addKeyboard('piano', 1, layered);
      mixer.assignController('piano', 'Korg');
      mixer.channelsFor('Korg', 0x90, 60, 90);
      mixer.assignController('piano', null);
      expect(mixer.channelsFor('Korg', 0x80, 60, 0), [0]);
      expect(mixer.channelsFor('Korg', 0x90, 60, 90), isNull);
    });

    test('giving a part to a controller silences no other', () {
      final piano = addKeyboard('piano', 1);
      addKeyboard('pad', 2);
      mixer.assignController('pad', 'SMK');
      expect(piano.mix.layered, isTrue);
      expect(mixer.channelsFor('Korg', 0x90, 60, 90), [0]);
    });

    test('the controller is saved with the mix', () {
      const mix = KeyboardMix(controller: 'Korg');
      expect(KeyboardMix.fromJson(mix.toJson()).controller, 'Korg');
      expect(mix.copyWith(volume: 3).controller, 'Korg');
      expect(mix.copyWith(controller: '').controller, isNull);
    });

    test('each part keeps its own keys and transposition', () {
      final right = addKeyboard(
        'right',
        1,
        const KeyboardMix(layered: true, lowKey: 60),
      );
      addKeyboard(
        'left',
        2,
        const KeyboardMix(layered: true, highKey: 59, transpose: -12),
      );
      press(right, 72);
      press(right, 48);
      expect(sink.take(), ['on 0 72 90', 'on 1 36 90']);
    });

    test('leaving the layer under a held key still releases it', () {
      final piano = addKeyboard('piano', 1, layered);
      addKeyboard('pad', 2, layered);
      press(piano, 60);
      mixer.update('pad', (m) => m.copyWith(layered: false));
      sink.take();
      release(piano, 60);
      expect(sink.take(), ['off 1 60', 'off 0 60']);
    });

    test('a cabled part is not played twice', () {
      final piano = addKeyboard('piano', 1, layered);
      addKeyboard('pad', 2, layered);
      graph.connect('piano', AudioPortId.midiOut, 'pad', AudioPortId.midiIn);
      mixer.layerNoteOn(piano, 60, 90);
      expect(sink.take(), isEmpty);
    });

    test('sustain and bend follow, level does not', () {
      final piano = addKeyboard('piano', 1, layered);
      addKeyboard('pad', 2, layered);
      mixer.layerControlChange(piano, 64, 127);
      mixer.layerPitchBend(piano, 8192);
      mixer.layerControlChange(piano, 7, 10);
      expect(sink.take(), ['cc 1 64 127', 'bend 1 0.0']);
    });
  });

  group('parts', () {
    test('a second part joins the first, up to all channels but one', () {
      final piano = addKeyboard('piano', 1);
      expect(mixer.addPart()!.mix.layered, isTrue);
      expect(piano.mix.layered, isTrue);
      while (mixer.canAddPart) {
        mixer.addPart();
      }
      expect(mixer.parts, hasLength(KeyboardMixer.partCount));
      expect(mixer.addPart(), isNull);
      expect(mixer.parts.map((p) => p.midiChannel), isNot(contains(10)));
    });

    test('a part moves to either side, and never out of the mixer', () {
      for (var i = 0; i < 4; i++) {
        addKeyboard('part-$i', i + 1);
      }
      List<String> order() => [for (final p in mixer.parts) p.id];
      mixer.movePart('part-3', 0);
      expect(order(), ['part-3', 'part-0', 'part-1', 'part-2']);
      mixer.movePart('part-3', 2);
      expect(order(), ['part-0', 'part-1', 'part-3', 'part-2']);
      mixer
        ..movePart('part-0', -1)
        ..movePart('part-2', 4);
      expect(order(), ['part-0', 'part-1', 'part-3', 'part-2']);
    });

    test('a third and a fourth sound play with the first two', () {
      // Two keyboards from the rack, never layered.
      final piano = addKeyboard('piano', 1);
      addKeyboard('strings', 2);
      mixer
        ..addPart()
        ..addPart();
      for (final channel in engine.channels) {
        channel.soundfontPath = riffMode;
      }
      press(piano, 60);
      expect(sink.take(), hasLength(4));
    });

    test('a keyboard added from the rack joins an existing layer', () {
      addKeyboard('piano', 1);
      expect(mixer.mixForNewKeyboard.layered, isFalse);
      mixer.addPart();
      expect(mixer.mixForNewKeyboard.layered, isTrue);
    });

    test('a scene comes back whole after a trip through storage', () {
      final piano = addKeyboard(
        'piano',
        1,
        const KeyboardMix(layered: true, lowKey: 60, transpose: 12),
      );
      final pad = mixer.addPart()!;
      rack.setPluginPatch(pad.id, 89);
      final scene = MixerScene.fromJson(MixerScene(
        name: 'Piano + Pad',
        parts: mixer.parts.map(ScenePart.of).toList(),
      ).toJson());

      rack
        ..removePlugin(pad.id)
        ..setPluginPatch('piano', 20);
      mixer.update('piano', (_) => const KeyboardMix());
      mixer.applyScene(scene);

      expect(mixer.parts, hasLength(2));
      expect(mixer.parts.first, same(piano));
      expect(piano.program, 0);
      expect(piano.mix.lowKey, 60);
      expect(piano.mix.transpose, 12);
      expect(mixer.parts.last.program, 89);

      // A smaller scene takes the extra keyboards away.
      mixer.applyScene(MixerScene(name: 'Piano', parts: [scene.parts.first]));
      expect(mixer.parts, [same(piano)]);
    });

    test('a sound missing from the file gives way to one it has', () {
      engine.sf2Presets[_sf] = {
        1: {5: 'Grand'},
      };
      addKeyboard('piano', 1);
      engine.channels[0]
        ..soundfontPath = _sf
        ..bank = 0
        ..program = 48;
      expect(engine.playablePatch(0), (bank: 1, program: 5));
      engine.channels[0]
        ..bank = 1
        ..program = 5;
      expect(engine.playablePatch(0), (bank: 1, program: 5));
    });

    test('a keyboard without a sound is not a part', () {
      rack.addPlugin(GrooveForgeKeyboardPlugin(
        id: 'silent',
        midiChannel: 1,
        soundfontPath: kMidiControllerOnlySoundfont,
      ));
      expect(mixer.parts, isEmpty);
    });

    test('the mix is saved with the project, and only when set', () {
      final keyboard = GrooveForgeKeyboardPlugin(id: 'a', midiChannel: 1);
      expect(keyboard.toJson()['state'], isNot(contains('mix')));
      const mix = KeyboardMix(
        volume: 70,
        pan: 10,
        muted: true,
        solo: true,
        layered: true,
        lowKey: 48,
        highKey: 72,
        transpose: -5,
      );
      final copy = GrooveForgeKeyboardPlugin.fromJson(
        keyboard.copyWith(mix: mix).toJson(),
      );
      expect(copy.mix.toJson(), mix.toJson());
      expect(copy.mix.toJson(), hasLength(8));
    });

    test('a damaged file cannot give an impossible mix', () {
      final mix = KeyboardMix.fromJson({'volume': 900, 'transpose': -99});
      expect(mix.volume, 127);
      expect(mix.transpose, -KeyboardMix.maxTranspose);
    });
  });
}
