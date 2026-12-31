import 'package:flutter/foundation.dart';

import '../constants/soundfont_sentinels.dart';
import '../models/grooveforge_keyboard_plugin.dart';
import '../models/keyboard_mix.dart';
import '../models/mixer_scene.dart';
import '../models/plugin_instance.dart';
import 'audio_engine.dart';
import 'mixer_controls.dart';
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

  /// How many parts the mixer offers to create: one for each MIDI channel
  /// but the drums'.
  static const int partCount = 15;

  /// How many parts a page of the mixer shows.
  static const int pageSize = 6;

  /// The MIDI channel (1-based) on which soundfonts play drums, whatever sound
  /// is chosen.
  static const int _drumChannel = 10;

  /// Told each key pressed on a controller while the ends of a split are
  /// being chosen, or null.
  ValueChanged<int>? onKeyPlayed;

  /// The faders and knobs of the player's controllers linked to this mixer.
  late final MixerControls controls = MixerControls(this);

  /// The channels each held key was layered on, by source channel and key.
  /// A key released after the layers changed must stop what it started.
  final Map<int, Set<int>> _held = {};

  /// The channels each key held on a controller was sent to by
  /// [channelsFor], so its release follows it even if the parts changed.
  final Map<(String, int), Set<int>> _heldByController = {};

  List<String> _controllers = const [];

  int _transpose = 0;

  /// Semitones every part is moved by, on top of its own transposition.
  int get transpose => _transpose;

  set transpose(int semitones) {
    _transpose = semitones.clamp(-12, 12);
    _syncEngine();
    notifyListeners();
  }

  /// Names of the MIDI controllers a part can be given to.
  List<String> get controllers => _controllers;

  set controllers(List<String> names) {
    _controllers = names;
    notifyListeners();
  }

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
      parts.length < partCount && _freeChannel != -1;

  /// The lowest MIDI channel (1-based) free for a part, or -1.
  int get _freeChannel {
    final used = {for (final p in _rack.plugins) p.midiChannel};
    for (var channel = 1; channel <= 16; channel++) {
      if (channel != _drumChannel && !used.contains(channel)) return channel;
    }
    return -1;
  }

  /// Sets the level of everything, from 0 to 1 of the master fader's travel.
  void setMaster(double position) => _engine.fluidSynthGain.value =
      position * AudioEngine.kFluidSynthGainMax;

  // ─── Changes ──────────────────────────────────────────────────────────────

  /// Gives [part] the mix [next]. If its keyboard stops playing it, what it
  /// was holding is let go: the release of the pedal or of the keys would go
  /// to the parts that are still played, and leave this one sounding.
  void _setMix(GrooveForgeKeyboardPlugin part, KeyboardMix next) {
    final before = part.mix;
    part.mix = next;
    final isLeft = before.layered && !next.layered ||
        next.controller != null && next.controller != before.controller;
    if (isLeft) _engine.releaseChannel(part.midiChannel - 1);
  }

  /// Replaces the mix of the keyboard [slotId] with what [change] makes of it.
  void update(String slotId, KeyboardMix Function(KeyboardMix mix) change) {
    final part = parts.where((p) => p.id == slotId).firstOrNull;
    if (part == null) return;
    _setMix(part, change(part.mix));
    _syncEngine();
    notifyListeners();
    _rack.scheduleSave();
  }

  /// Has [controller] alone play the part [slotId], or any with null.
  ///
  /// The part is switched on, as it is wanted. When none was, all are: from
  /// then on only parts that are on play, and none should fall silent.
  void assignController(String slotId, String? controller) {
    if (controller != null && !parts.any((p) => p.mix.layered)) {
      for (final part in parts) {
        part.mix = part.mix.copyWith(layered: true);
      }
    }
    update(
      slotId,
      (mix) => mix.copyWith(
        controller: controller ?? '',
        layered: controller != null || mix.layered,
      ),
    );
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
      midiChannel: _freeChannel,
      soundfontPath: soundfontPath ?? _engine.loadedSoundfonts.firstOrNull,
      mix: const KeyboardMix(layered: true),
    );
    _rack.addPlugin(part);
    notifyListeners();
    return part;
  }

  /// Moves the part [slotId] to [place] (from 0), the others closing up. Only
  /// the order changes: each keeps its channel, sound and mix.
  void movePart(String slotId, int place) {
    final all = parts;
    final from = all.indexWhere((p) => p.id == slotId);
    if (from == -1 || place == from) return;
    if (place < 0 || place >= all.length) return;
    // The rack also holds modules that are not parts, hence its own indexes.
    final target = _rack.plugins.indexOf(all[place]);
    _rack.reorderPlugins(
      _rack.plugins.indexOf(all[from]),
      place > from ? target + 1 : target,
    );
    notifyListeners();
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
      ..customName = part.customName;
    _setMix(keyboard, part.mix);
    _rack.setPluginSoundfont(keyboard.id, _soundfontOf(part));
  }

  /// Adds a keyboard with the sound and mix of [part], on a free channel.
  void _addScenePart(ScenePart part) {
    final channel = _freeChannel;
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

  /// Whether [part] is not one of those sounding now: silenced, or off while
  /// others are on. Shown dimmed.
  bool isResting(GrooveForgeKeyboardPlugin part) =>
      !isAudible(part) ||
      (!part.mix.layered && parts.any((p) => p.mix.layered));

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
        _isQuiet(channel, part)
            ? const ChannelZone.none()
            : ChannelZone(
                lowKey: mix.lowKey,
                highKey: mix.highKey,
                // Only a part's keys: a drum kit's would change drums.
                transpose:
                    part == null ? 0 : mix.transpose + _transpose,
              ),
      );
    }
  }

  /// Whether keys on [channel] must not sound there, because the parts that
  /// are on play them instead.
  bool _isQuiet(int channel, GrooveForgeKeyboardPlugin? part) =>
      part == null ? isUnclaimed(channel) : isSwitchedOff(part);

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

  /// The part a controller plays unless told otherwise: the one on the lowest
  /// channel, as controllers leave the factory on channel 1.
  GrooveForgeKeyboardPlugin? get _mainPart {
    GrooveForgeKeyboardPlugin? main;
    for (final p in parts) {
      if (main == null || p.midiChannel < main.midiChannel) main = p;
    }
    return main;
  }

  /// Whether [part] is switched off while others are on. Its keyboard then
  /// plays those, and the part itself keeps quiet.
  ///
  /// Only the main part is concerned: another one switched off can still be
  /// played alone, from a second controller on its own channel.
  bool isSwitchedOff(GrooveForgeKeyboardPlugin part) =>
      !part.mix.layered &&
      part.id == _mainPart?.id &&
      parts.any((p) => p.mix.layered);

  /// The channels (0-based) that play along when [source] receives a note.
  ///
  /// Instruments already cabled to [source] are left out: the cable brings
  /// them the note, and they would sound it twice.
  Set<int> _layerChannels(PluginInstance source) {
    if (source is! GrooveForgeKeyboardPlugin || !_isPart(source)) {
      return const {};
    }
    if (!source.mix.layered && !isSwitchedOff(source)) return const {};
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

  /// The channels (0-based) that must play a message from [controller], once
  /// a part has been given to a controller; null leaves it to its channel.
  ///
  /// Two controllers usually send on the same channel, so the channel says
  /// nothing about which one was played: the parts are found by name.
  Iterable<int>? channelsFor(
    String controller,
    int status,
    int data1,
    int data2,
  ) {
    final command = status & 0xF0;
    final isNoteOn = command == 0x90 && data2 > 0;
    if (!isNoteOn && (command == 0x80 || command == 0x90)) {
      return _heldByController.remove((controller, data1));
    }
    if (!parts.any((p) => p.mix.controller != null)) return null;
    if (_isOtherInstrument(status & 0x0F)) return null;
    final targets = {
      for (final p in parts)
        if (p.mix.layered && (p.mix.controller ?? controller) == controller)
          p.midiChannel - 1,
    };
    if (isNoteOn) (_heldByController[(controller, data1)] ??= {}).addAll(targets);
    // A level knob moves one fader, as it does without assignments.
    final isLevel = command == 0xB0 &&
        (data1 == AudioEngine.volumeCc || data1 == AudioEngine.panCc);
    return isLevel ? targets.take(1) : targets;
  }

  /// Whether [channel] (0-based) belongs to something other than a part, such
  /// as a drum kit, which goes on answering its channel.
  bool _isOtherInstrument(int channel) =>
      !parts.any((p) => p.midiChannel == channel + 1) &&
      _rack.plugins.any((p) => p.midiChannel == channel + 1);

  /// Whether nothing in the rack listens to [channel] (0-based) while parts
  /// are on. Taking the first sound out of the mixer leaves the controller on
  /// such a channel: the parts that remain must answer it.
  bool isUnclaimed(int channel) =>
      !_rack.plugins.any((p) => p.midiChannel == channel + 1) &&
      parts.any((p) => p.mix.layered);

  /// Plays a message received on a channel that [isUnclaimed] on every part
  /// that is on. [command] is the status byte without its channel.
  void playUnclaimed(int channel, int command, int data1, int data2) {
    final targets = {
      for (final p in parts)
        if (p.mix.layered) p.midiChannel - 1,
    };
    final id = _heldIdOn(channel + 1, data1);
    switch (command) {
      case 0x90 when data2 > 0:
        _start(id, targets, data1, data2);
      case 0x80 || 0x90:
        _stop(id, data1);
      case 0xE0:
        _bend(targets, data2 << 7 | data1);
      case 0xB0:
        _control(targets, data1, data2);
      case 0xD0:
        _control(targets, _engine.aftertouchDestCc.value, data1);
    }
  }

  /// Plays [key] on [channels], remembering them for its release.
  void _start(int id, Set<int> channels, int key, int velocity) {
    if (channels.isEmpty) return;
    (_held[id] ??= {}).addAll(channels);
    for (final channel in channels) {
      _engine.playNote(channel: channel, key: key, velocity: velocity);
    }
  }

  /// Plays [key] from a keyboard on the screen: on every part that is on, or
  /// on the main one when none is.
  void playKey(int key, int velocity) {
    final main = _mainPart;
    final targets = {
      for (final p in parts)
        if (p.mix.layered) p.midiChannel - 1,
      if (main != null && !parts.any((p) => p.mix.layered))
        main.midiChannel - 1,
    };
    _start(_heldIdOn(_screenChannel, key), targets, key, velocity);
  }

  /// Releases a key [playKey] pressed.
  void releaseKey(int key) => _stop(_heldIdOn(_screenChannel, key), key);

  /// Stands for the screen in [_held], beside the sixteen channels.
  static const int _screenChannel = 17;

  /// Releases [key] wherever [_start] played it.
  void _stop(int id, int key) {
    final channels = _held.remove(id);
    if (channels == null) return;
    for (final channel in channels) {
      _engine.stopNote(channel: channel, key: key);
    }
  }

  /// Bends [channels] to [value] (0–16383).
  void _bend(Set<int> channels, int value) {
    for (final channel in channels) {
      _engine.setPitchBend(channel: channel, value: value);
    }
  }

  /// Sends a controller to [channels]. Level and pan stay out: each part has
  /// its own fader.
  void _control(Set<int> channels, int controller, int value) {
    if (controller == AudioEngine.volumeCc) return;
    if (controller == AudioEngine.panCc) return;
    for (final channel in channels) {
      _engine.setControlChange(
        channel: channel,
        controller: controller,
        value: value,
      );
    }
  }

  /// Identifies [key] held on a MIDI channel (1-based), for [_held].
  int _heldIdOn(int midiChannel, int key) => midiChannel << 7 | key;

  /// Plays a key received by [source] on the parts layered with it.
  void layerNoteOn(PluginInstance source, int key, int velocity) => _start(
        _heldIdOn(source.midiChannel, key),
        _layerChannels(source),
        key,
        velocity,
      );

  /// Releases a key on every part [layerNoteOn] played it on.
  void layerNoteOff(PluginInstance source, int key) =>
      _stop(_heldIdOn(source.midiChannel, key), key);

  /// Bends the parts layered with [source] along with it.
  void layerPitchBend(PluginInstance source, int value) =>
      _bend(_layerChannels(source), value);

  /// Sends a controller (sustain, modulation…) to the parts layered with
  /// [source].
  void layerControlChange(PluginInstance source, int controller, int value) =>
      _control(_layerChannels(source), controller, value);

  @override
  void dispose() {
    _rack.removeListener(_syncEngine);
    _engine.onMixerControl = null;
    controls.dispose();
    super.dispose();
  }
}
