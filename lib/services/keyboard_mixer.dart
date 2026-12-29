import 'package:flutter/foundation.dart';

import '../constants/soundfont_sentinels.dart';
import '../models/grooveforge_keyboard_plugin.dart';
import '../models/keyboard_mix.dart';
import '../models/mixer_scene.dart';
import '../models/plugin_instance.dart';
import 'audio_engine.dart';
import 'rack_state.dart';

/// The rack's keyboards seen as the parts of a mixer: levels, solo and mute,
/// key ranges, and layers that sound together from one keyboard.
///
/// The settings live in each keyboard ([GrooveForgeKeyboardPlugin.mix]), so
/// they are saved, undone and duplicated with it. This class changes them and
/// keeps the engine in step.
///
/// It notifies on its own rather than through [RackState]: a fader sends
/// dozens of values a second, and rebuilding the whole rack for each would
/// take time away from incoming notes.
class KeyboardMixer extends ChangeNotifier {
  /// Follows [_rack] and drives [_engine].
  KeyboardMixer(this._rack, this._engine) {
    _rack.addListener(_syncEngine);
    _engine.onMixerControl = _onControl;
  }

  final RackState _rack;
  final AudioEngine _engine;

  /// How many parts the mixer offers to create. A rack that already holds
  /// more keyboards still shows them all.
  static const int partCount = 6;

  /// The channels each held key was layered on, by source channel and key.
  /// A key released after the layers changed must stop what it started.
  final Map<int, Set<int>> _held = {};

  /// The keyboards that play a sound of their own, in rack order. One set to
  /// "None (MIDI only)" is silent, so it has nothing to mix.
  List<GrooveForgeKeyboardPlugin> get parts => [
        for (final p in _rack.plugins)
          if (p is GrooveForgeKeyboardPlugin && _isPart(p)) p,
      ];

  /// Whether [keyboard] sounds, on a real MIDI channel.
  bool _isPart(GrooveForgeKeyboardPlugin keyboard) =>
      keyboard.soundfontPath != kMidiControllerOnlySoundfont &&
      keyboard.midiChannel >= 1 &&
      keyboard.midiChannel <= 16;

  /// Whether another part can be added: a free strip and a free MIDI channel.
  bool get canAddPart =>
      parts.length < partCount && _rack.nextAvailableMidiChannel() != -1;

  // ─── Changes ──────────────────────────────────────────────────────────────

  /// Replaces the mix of the keyboard [slotId] with what [change] makes of it.
  void update(String slotId, KeyboardMix Function(KeyboardMix mix) change) {
    final part = parts.where((p) => p.id == slotId).firstOrNull;
    if (part == null) return;
    part.mix = change(part.mix);
    _syncEngine();
    notifyListeners();
    _rack.scheduleSave();
  }

  /// The mix of a keyboard added from the rack: it joins the layer when there
  /// is one, so it is heard with the sounds already playing together.
  KeyboardMix get mixForNewKeyboard =>
      KeyboardMix(layered: parts.any((p) => p.mix.layered));

  /// Adds a keyboard on [soundfontPath] that plays together with the others,
  /// and returns it, or null when there is no room ([canAddPart]).
  ///
  /// A new part is wanted under the same keys: a pad behind a piano. When no
  /// part is layered yet, all of them join, or the new one would be layered
  /// with nothing and stay silent.
  GrooveForgeKeyboardPlugin? addPart({String? soundfontPath}) {
    if (!canAddPart) return null;
    final existing = parts;
    if (!existing.any((p) => p.mix.layered)) {
      for (final part in existing) {
        part.mix = part.mix.copyWith(layered: true);
      }
    }
    final part = GrooveForgeKeyboardPlugin(
      id: _rack.generateSlotId(),
      midiChannel: _rack.nextAvailableMidiChannel(),
      soundfontPath: soundfontPath ?? _engine.loadedSoundfonts.firstOrNull,
      mix: const KeyboardMix(layered: true),
    );
    _rack.addPlugin(part);
    notifyListeners();
    return part;
  }

  /// Turns the mixer into [scene]: its sounds, levels, layers and key ranges.
  ///
  /// Keyboards are reused in place, and only added or removed for the
  /// difference: one that keeps its soundfont changes sound at once, where a
  /// new one would have to load the file.
  void applyScene(MixerScene scene) {
    final wanted = scene.parts;
    if (wanted.isEmpty) return;
    for (final extra in parts.skip(wanted.length).toList()) {
      _rack.removePlugin(extra.id);
    }
    final existing = parts;
    for (final (index, scenePart) in wanted.indexed) {
      if (index < existing.length) {
        _changeInto(existing[index], scenePart);
      } else {
        _addScenePart(scenePart);
      }
    }
    notifyListeners();
  }

  /// The soundfont of [part], or the default one if its file is gone.
  String? _soundfontOf(ScenePart part) =>
      _engine.loadedSoundfonts.contains(part.soundfontPath)
          ? part.soundfontPath
          : _engine.loadedSoundfonts.firstOrNull;

  /// Gives [keyboard] the sound and mix of [part].
  void _changeInto(GrooveForgeKeyboardPlugin keyboard, ScenePart part) {
    keyboard
      ..program = part.program
      ..bank = part.bank
      ..customName = part.customName
      ..mix = part.mix;
    _rack.setPluginSoundfont(keyboard.id, _soundfontOf(part));
  }

  /// Adds a keyboard with the sound and mix of [part], on a free channel.
  void _addScenePart(ScenePart part) {
    final channel = _rack.nextAvailableMidiChannel();
    if (channel == -1) return;
    _rack.addPlugin(
      GrooveForgeKeyboardPlugin(
        id: _rack.generateSlotId(),
        midiChannel: channel,
        soundfontPath: _soundfontOf(part),
        bank: part.bank,
        program: part.program,
        mix: part.mix,
      )..customName = part.customName,
    );
  }

  /// Whether [part] is heard: not muted, and solo if any part is.
  bool isAudible(GrooveForgeKeyboardPlugin part) {
    if (part.mix.muted) return false;
    return part.mix.solo || !parts.any((p) => p.mix.solo);
  }

  /// Gives every channel the level and keys of its part.
  ///
  /// All sixteen, so a channel whose keyboard was removed or moved goes back
  /// to normal for the next instrument. The engine skips what did not change.
  void _syncEngine() {
    final byChannel = {for (final p in parts) p.midiChannel - 1: p};
    for (var channel = 0; channel < 16; channel++) {
      final part = byChannel[channel];
      final mix = part?.mix ?? const KeyboardMix();
      final audible = part == null || isAudible(part);
      _engine.setChannelLevel(
        channel,
        volume: audible ? mix.volume : 0,
        pan: mix.pan,
      );
      _engine.setChannelZone(
        channel,
        ChannelZone(
          lowKey: mix.lowKey,
          highKey: mix.highKey,
          transpose: mix.transpose,
        ),
      );
    }
  }

  /// Moves a part's fader or pan from a controller's own knob. Returns false
  /// for a channel without a part: a drum kit keeps its raw controllers.
  bool _onControl(int channel, int controller, int value) {
    final part = parts.where((p) => p.midiChannel - 1 == channel).firstOrNull;
    if (part == null) return false;
    update(
      part.id,
      (mix) => controller == AudioEngine.volumeCc
          ? mix.copyWith(volume: value)
          : mix.copyWith(pan: value),
    );
    return true;
  }

  // ─── Layers ───────────────────────────────────────────────────────────────

  /// The channels (0-based) that play along when [source] receives a note.
  ///
  /// Instruments already cabled to [source] are left out: the cable brings
  /// them the note, and they would sound it twice.
  Set<int> _layerChannels(PluginInstance source) {
    if (source is! GrooveForgeKeyboardPlugin) return const {};
    if (!source.mix.layered || !_isPart(source)) return const {};
    final cabled = {
      for (final p in _rack.cabledInstruments(source)) p.midiChannel,
    };
    return {
      for (final p in parts)
        if (p.mix.layered &&
            p.midiChannel != source.midiChannel &&
            !cabled.contains(p.midiChannel))
          p.midiChannel - 1,
    };
  }

  /// Identifies a key held on a keyboard, for [_held].
  int _heldId(PluginInstance source, int key) => source.midiChannel << 7 | key;

  /// Plays a key received by [source] on the parts layered with it.
  void layerNoteOn(PluginInstance source, int key, int velocity) {
    final channels = _layerChannels(source);
    if (channels.isEmpty) return;
    (_held[_heldId(source, key)] ??= {}).addAll(channels);
    for (final channel in channels) {
      _engine.playNote(channel: channel, key: key, velocity: velocity);
    }
  }

  /// Releases a key on every part [layerNoteOn] played it on.
  void layerNoteOff(PluginInstance source, int key) {
    final channels = _held.remove(_heldId(source, key));
    if (channels == null) return;
    for (final channel in channels) {
      _engine.stopNote(channel: channel, key: key);
    }
  }

  /// Bends the parts layered with [source] along with it.
  void layerPitchBend(PluginInstance source, int value) {
    for (final channel in _layerChannels(source)) {
      _engine.setPitchBend(channel: channel, value: value);
    }
  }

  /// Sends a controller (sustain, modulation…) to the parts layered with
  /// [source]. Level and pan stay out: each part has its own fader.
  void layerControlChange(PluginInstance source, int controller, int value) {
    if (controller == AudioEngine.volumeCc) return;
    if (controller == AudioEngine.panCc) return;
    for (final channel in _layerChannels(source)) {
      _engine.setControlChange(
        channel: channel,
        controller: controller,
        value: value,
      );
    }
  }

  @override
  void dispose() {
    _rack.removeListener(_syncEngine);
    _engine.onMixerControl = null;
    super.dispose();
  }
}
