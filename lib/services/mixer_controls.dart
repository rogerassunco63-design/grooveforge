import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/song_stem.dart';
import 'keyboard_mixer.dart';
import 'song_player.dart';

/// What a fader, knob or button of a MIDI controller can move: something on a
/// strip of the mixer, its master, or the song player.
enum MixerControlKind {
  volume(ControlPlace.strip),
  pan(ControlPlace.strip),
  on(ControlPlace.strip),
  mute(ControlPlace.strip),
  master,
  songPlay,
  songStop,
  songPrevious,
  songNext,
  songBack,
  songForward,
  songLoop,
  songVolume,
  stemVolume(ControlPlace.stem),
  stemMute(ControlPlace.stem),
  stemSolo(ControlPlace.stem);

  const MixerControlKind([this.place = ControlPlace.single]);

  /// What there is one of these for.
  final ControlPlace place;
}

/// Where a control belongs: to each strip of the mixer, to each instrument of
/// a song that was split, or to nothing in particular.
enum ControlPlace { strip, stem, single }

/// One thing to move: a [kind], on the strip or instrument at [part] (from 0).
/// What there is a single one of is always on 0.
typedef MixerControl = ({MixerControlKind kind, int part});

/// One physical control: the controller's name, and the MIDI channel and
/// control change number it sends.
typedef ControlSource = ({String controller, int channel, int cc});

/// The links between the player's hardware and the mixer, learnt by moving
/// the control.
///
/// A link names a strip by its place, not by its sound: the first fader moves
/// the first strip whatever scene is called. Links belong to the app, like
/// the scenes, and to one controller each, so two can be connected at once.
class MixerControls extends ChangeNotifier {
  /// Links that move the parts of [_mixer].
  MixerControls(this._mixer);

  static const String _key = 'mixer_controls';

  /// The master's place among the controls.
  static const MixerControl master = (kind: MixerControlKind.master, part: 0);

  final KeyboardMixer _mixer;
  final Map<ControlSource, MixerControl> _links = {};

  /// The last value of each linked switch, to tell a press from a release.
  final Map<ControlSource, int> _lastValues = {};

  bool _isLearning = false;
  MixerControl? _selected;

  /// Whether [_selected] was reached from the strip before, not touched by the
  /// player. Controls already linked are then left alone: a fader sends dozens
  /// of values as it moves, and must not be linked to the next strip as well.
  bool _isChained = false;

  /// Whether the mixer shows its links instead of its faders.
  bool get isLearning => _isLearning;

  /// What the next control moved will be linked to, or null.
  MixerControl? get selected => _selected;

  /// The control changes linked to [control], one per controller at most.
  List<int> ccsOf(MixerControl control) => [
        for (final MapEntry(:key, :value) in _links.entries)
          if (value == control) key.cc,
      ];

  // ─── Learning ─────────────────────────────────────────────────────────────

  /// Starts or ends learning.
  void setLearning(bool value) {
    _isLearning = value;
    _selected = null;
    _isChained = false;
    notifyListeners();
  }

  /// Waits for a control to link to [control].
  void select(MixerControl control) {
    _selected = control;
    _isChained = false;
    notifyListeners();
  }

  /// Removes every link to [control].
  Future<void> unlink(MixerControl control) {
    _links.removeWhere((_, linked) => linked == control);
    return _save();
  }

  /// Links [source] to what is selected, then selects the same thing on the
  /// next strip: eight faders are linked by moving them in turn. Returns
  /// false when the message was not for learning.
  bool _learn(ControlSource source) {
    final control = _selected;
    if (control == null) return false;
    if (_isChained && _links.containsKey(source)) return false;
    if (!_canLink(source.cc)) return false;
    // A controller has one control for each thing, and the new one wins.
    _links
      ..removeWhere(
        (old, linked) =>
            linked == control && old.controller == source.controller,
      )
      ..[source] = control;
    _isChained = true;
    _selected = _after(control);
    _save();
    return true;
  }

  /// The same thing as [control] on the next strip, or null at the end.
  MixerControl? _after(MixerControl control) {
    final count = switch (control.kind.place) {
      ControlPlace.strip => _mixer.parts.length,
      ControlPlace.stem => SongStem.values.length,
      ControlPlace.single => 1,
    };
    final next = control.part + 1;
    return next < count ? (kind: control.kind, part: next) : null;
  }

  /// Whether [cc] can be a fader, knob or button. Bank selection comes along
  /// with a program change, 64 is the sustain pedal, and from 120 on they are
  /// orders such as "all notes off".
  static bool _canLink(int cc) =>
      cc != 0 && cc != 32 && cc != 64 && cc < 120;

  // ─── Playing ──────────────────────────────────────────────────────────────

  /// Takes the message [data] from [controller]. Returns true when it was for
  /// the mixer, and must not reach the sounds.
  bool handle(String controller, List<int> data) {
    if (data.length < 3 || data[0] & 0xF0 != 0xB0) return false;
    final source = (controller: controller, channel: data[0] & 0x0F, cc: data[1]);
    if (_learn(source)) return true;
    final control = _links[source];
    if (control == null) return false;
    _move(control, source, data[2]);
    return true;
  }

  /// Moves [control] to [value], 0–127.
  void _move(MixerControl control, ControlSource source, int value) {
    if (control.kind.place == ControlPlace.stem) {
      _moveStem(control, source, value);
      return;
    }
    if (control.kind.place == ControlPlace.single) {
      _moveOther(control.kind, source, value);
      return;
    }
    // A strip that this mixer does not have.
    final part = _mixer.parts.elementAtOrNull(control.part);
    if (part == null) return;
    switch (control.kind) {
      case MixerControlKind.volume:
        _mixer.update(part.id, (mix) => mix.copyWith(volume: value));
      case MixerControlKind.pan:
        _mixer.update(part.id, (mix) => mix.copyWith(pan: value));
      case MixerControlKind.on when _isPress(source, value):
        _mixer.update(part.id, (mix) => mix.copyWith(layered: !mix.layered));
      case MixerControlKind.mute when _isPress(source, value):
        _mixer.update(part.id, (mix) => mix.copyWith(muted: !mix.muted));
      case _:
        break;
    }
  }

  /// Moves an instrument of the song now open.
  void _moveStem(MixerControl control, ControlSource source, int value) {
    final stem = SongStem.values.elementAtOrNull(control.part);
    if (stem == null) return;
    final player = SongPlayer.instance;
    switch (control.kind) {
      case MixerControlKind.stemVolume:
        player.updateStem(stem, (mix) => mix.copyWith(volume: value));
      case MixerControlKind.stemMute when _isPress(source, value):
        player.updateStem(stem, (mix) => mix.copyWith(muted: !mix.muted));
      case MixerControlKind.stemSolo when _isPress(source, value):
        player.updateStem(stem, (mix) => mix.copyWith(solo: !mix.solo));
      case _:
        break;
    }
  }

  /// Moves the master or the song player.
  void _moveOther(MixerControlKind kind, ControlSource source, int value) {
    final player = SongPlayer.instance;
    if (kind == MixerControlKind.master) {
      _mixer.setMaster(value / 127);
    } else if (kind == MixerControlKind.songVolume) {
      player.setVolume(value);
    } else if (_isPress(source, value)) {
      _press(kind, player);
    }
  }

  /// Does what the button [kind] of the song player does on screen.
  void _press(MixerControlKind kind, SongPlayer player) {
    switch (kind) {
      case MixerControlKind.songPlay:
        player.toggle();
      case MixerControlKind.songStop:
        player.stop();
      case MixerControlKind.songPrevious:
        player.previous();
      case MixerControlKind.songNext:
        player.next();
      case MixerControlKind.songBack:
        player.seekBy(-SongPlayer.skip);
      case MixerControlKind.songForward:
        player.seekBy(SongPlayer.skip);
      case MixerControlKind.songLoop:
        player.stepLoop();
      case _:
        break;
    }
  }

  /// Whether [value] is a button going down. Some send the same value at each
  /// press and nothing on release; a knob counts once, as it passes the middle.
  bool _isPress(ControlSource source, int value) {
    final last = _lastValues[source] ?? 0;
    _lastValues[source] = value;
    return value >= 64 && (last < 64 || last == value);
  }

  // ─── Storage ──────────────────────────────────────────────────────────────

  /// Reads the saved links.
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_key);
    if (stored == null) return;
    _links.clear();
    _addAll(jsonDecode(stored) as List<dynamic>);
    notifyListeners();
  }

  /// Adds the links of a copy made with [toJson], over those already here.
  Future<void> merge(List<dynamic> json) {
    _addAll(json);
    return _save();
  }

  /// Reads links into the map, leaving out any that makes no sense.
  void _addAll(List<dynamic> json) {
    for (final entry in json) {
      try {
        final link = entry as Map<String, dynamic>;
        final source = (
          controller: link['controller'] as String,
          channel: link['channel'] as int,
          cc: link['cc'] as int,
        );
        _links[source] = (
          kind: MixerControlKind.values.byName(link['kind'] as String),
          part: link['part'] as int,
        );
      } catch (error) {
        debugPrint('MixerControls: skipping a link: $error');
      }
    }
  }

  /// The links as stored.
  List<Map<String, dynamic>> toJson() => [
        for (final MapEntry(:key, :value) in _links.entries)
          {
            'controller': key.controller,
            'channel': key.channel,
            'cc': key.cc,
            'kind': value.kind.name,
            'part': value.part,
          },
      ];

  /// Writes the links to the device.
  Future<void> _save() async {
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(toJson()));
  }
}
