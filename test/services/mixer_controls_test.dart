// Tests for the faders, knobs and buttons linked to the mixer: learning them,
// what they move, and the safety copy that carries them with the scenes.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/models/grooveforge_keyboard_plugin.dart';
import 'package:grooveforge/models/mixer_scene.dart';
import 'package:grooveforge/services/audio_engine.dart';
import 'package:grooveforge/services/audio_graph.dart';
import 'package:grooveforge/services/mixer_backup.dart';
import 'package:grooveforge/services/mixer_controls.dart';
import 'package:grooveforge/services/mixer_scenes.dart';
import 'package:grooveforge/services/rack_state.dart';
import 'package:grooveforge/services/transport_engine.dart';

import '../support/recording_midi_sink.dart';

/// A soundfont path the engine believes is loaded.
const _sf = '/data/soundfonts/default.sf2';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AudioEngine engine;
  late RackState rack;
  late MixerControls controls;

  /// Sends control change [cc] at [value] from [controller].
  bool move(int cc, int value, {String controller = 'SMK', int channel = 0}) =>
      controls.handle(controller, [0xB0 | channel, cc, value]);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    engine = AudioEngine()..loadedSoundfonts.add(_sf);
    rack = RackState(engine, TransportEngine(), AudioGraph());
    engine.riffSink = RecordingMidiSink();
    for (var i = 0; i < 3; i++) {
      rack.addPlugin(GrooveForgeKeyboardPlugin(
        id: 'part-$i',
        midiChannel: i + 1,
        soundfontPath: _sf,
      ));
      engine.channels[i].soundfontPath = riffMode;
    }
    controls = rack.mixer.controls;
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    rack.dispose();
  });

  int volumeOf(int part) => rack.mixer.parts[part].mix.volume;

  test('faders moved in turn are linked to one strip each', () {
    controls
      ..setLearning(true)
      ..select((kind: MixerControlKind.volume, part: 0));
    // A moving fader sends many values: only the first one links it.
    expect(move(21, 10), isTrue);
    move(21, 40);
    move(21, 60);
    move(22, 5);
    // Trying one already linked does not take it to the strip that waits.
    move(21, 60);
    move(23, 5);
    expect(controls.selected, isNull);
    controls.setLearning(false);

    move(22, 77);
    expect([for (var i = 0; i < 3; i++) volumeOf(i)], [60, 77, 100]);
  });

  test('an unlinked control reaches the sounds', () {
    expect(move(21, 10), isFalse);
    expect(controls.handle('SMK', [0x90, 60, 90]), isFalse);
  });

  test('the pedal is never linked', () {
    controls.select(MixerControls.master);
    expect(move(64, 127), isFalse);
    expect(controls.ccsOf(MixerControls.master), isEmpty);
  });

  test('two controllers can send the same number for different things', () {
    controls.select((kind: MixerControlKind.volume, part: 0));
    move(21, 1);
    controls.select((kind: MixerControlKind.volume, part: 1));
    move(21, 1, controller: 'microKEY');
    move(21, 30);
    move(21, 90, controller: 'microKEY');
    expect([volumeOf(0), volumeOf(1)], [30, 90]);
  });

  test('a button switches at each press, not at its release', () {
    controls.select((kind: MixerControlKind.mute, part: 2));
    move(30, 127);
    bool muted() => rack.mixer.parts[2].mix.muted;
    move(30, 0);
    expect(muted(), isFalse);
    move(30, 127);
    expect(muted(), isTrue);
    move(30, 0);
    expect(muted(), isTrue);
    move(30, 127);
    expect(muted(), isFalse);
  });

  test('the master follows its fader, and a missing strip is ignored', () {
    controls.select(MixerControls.master);
    move(40, 1);
    move(40, 127);
    expect(engine.fluidSynthGain.value, AudioEngine.kFluidSynthGainMax);
    controls.select((kind: MixerControlKind.volume, part: 2));
    move(41, 1);
    rack.removePlugin('part-2');
    expect(move(41, 50), isTrue);
  });

  test('links are kept, and can be removed', () async {
    const fader = (kind: MixerControlKind.volume, part: 0);
    controls.select(fader);
    move(21, 1);
    await Future<void>.delayed(Duration.zero);
    final later = MixerControls(rack.mixer);
    await later.load();
    expect(later.ccsOf(fader), [21]);
    await later.unlink(fader);
    expect(later.ccsOf(fader), isEmpty);
  });

  test('a copy brings scenes and links back, over nothing', () async {
    final scenes = MixerScenes.instance;
    await scenes.load();
    MixerScene scene(String name) => MixerScene(
          name: name,
          parts: rack.mixer.parts.map(ScenePart.of).toList(),
        );
    await scenes.put(0, scene('Piano'));
    await scenes.put(5, scene('Pad'));
    controls.select(MixerControls.master);
    move(40, 1);
    final copy = MixerBackup.encode(scenes, controls);

    // As after uninstalling, with a new scene already made.
    await scenes.remove(5);
    await scenes.put(0, scene('New'));
    await controls.unlink(MixerControls.master);
    expect(await MixerBackup.restore(copy, scenes, controls), 2);
    expect([scenes[0]?.name, scenes[1]?.name, scenes[5]?.name],
        ['New', 'Piano', 'Pad']);
    expect(controls.ccsOf(MixerControls.master), [40]);

    expect(await MixerBackup.restore('not a copy', scenes, controls), isNull);
    expect(await MixerBackup.restore('{}', scenes, controls), isNull);
    for (final place in [0, 1, 5]) {
      await scenes.remove(place);
    }
  });
}
