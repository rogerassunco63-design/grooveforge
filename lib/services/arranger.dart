import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/arranger_style.dart';
import '../models/drum_pattern_data.dart';
import '../models/held_chord.dart';
import 'arranger_backing.dart';
import 'arranger_player.dart';
import 'arranger_style_builder.dart';
import 'drum_pattern_registry.dart';

/// The synth the band of the arranger plays on, given by the audio engine.
abstract interface class BandSynth {
  /// Loads the band's own synth and returns its id, or -1.
  Future<int> loadBandSynth();

  /// Puts [sound] on [channel] of the synth [id].
  Future<void> setBandSound(int id, int channel, BandSound sound);

  /// Sets the level of [channel] of the synth [id], from 0 to 127.
  void setBandVolume(int id, int channel, int volume);
}

/// The arranger: a rhythm with its band, started and led by the player's
/// left hand, as on an arranger keyboard.
///
/// One for the whole app, so it goes on while another screen is open.
class Arranger extends ChangeNotifier {
  /// Creates an arranger playing through [player], for tests.
  @visibleForTesting
  Arranger(this._player);

  /// The app's own.
  static final Arranger instance = Arranger(ArrangerPlayer());

  final ArrangerPlayer _player;

  static const String _styleKey = 'arranger_style';
  static const String _splitKey = 'arranger_split';
  static const String _leftKey = 'arranger_left_sounds';
  static const String _volumeKey = 'arranger_volume_';

  /// Loudest a part can be, the top of a MIDI volume.
  static const int maxVolume = 127;

  static const double minTempo = 40;
  static const double maxTempo = 240;

  /// Keys below this one are the left hand's, unless changed: F sharp 3, as
  /// arranger keyboards leave the factory.
  static const int _defaultSplit = 54;

  BandSynth? _band;
  int _synth = -1;
  Future<void>? _opening;
  Timer? _watch;

  final Map<ArrangerPart, int> _volumes = {
    ArrangerPart.drums: 100,
    ArrangerPart.bass: 100,
    ArrangerPart.chords: 78,
    ArrangerPart.picking: 70,
    ArrangerPart.pad: 60,
  };
  final Set<ArrangerPart> _muted = {};

  /// Keys the left hand holds, and those that were kept from sounding.
  final Set<int> _leftKeys = {};
  final Set<int> _silencedKeys = {};

  ArrangerStyle? _style;
  double _tempo = 100;
  int _main = 0;
  int _split = _defaultSplit;
  bool _isShown = false;
  bool _followsLeft = true;
  bool _leftSounds = false;
  bool _startsWithChord = false;
  HeldChord? _chord;
  int _transpose = 0;
  int _section = -1;
  int _waiting = -1;
  int _beat = 0;
  int _bar = 0;
  List<ArrangerStyle>? _styles;
  final List<DateTime> _taps = [];

  // ─── What is shown ────────────────────────────────────────────────────────

  bool get isSupported => _player.isSupported;

  /// Whether the band's sounds are loaded.
  bool get isReady => _synth != -1;

  ArrangerStyle? get style => _style;
  double get tempo => _tempo;

  /// The variation playing or to come, 0 (A) to 3 (D).
  int get main => _main;

  /// Lowest key of the right hand.
  int get split => _split;

  /// Whether the keys under [split] give the chord ("ACMP").
  bool get followsLeft => _followsLeft;

  /// Whether they also sound.
  bool get leftSounds => _leftSounds;

  /// Whether the rhythm waits for a chord to start.
  bool get startsWithChord => _startsWithChord;

  /// The chord followed, or null before the first.
  HeldChord? get chord => _chord;

  /// The [ArrangerSection] playing and the one that waits, or -1.
  int get section => _section;
  int get waiting => _waiting;
  bool get isPlaying => _section != -1;

  /// The beat of the bar and the bar of the section, from 0.
  int get beat => _beat;
  int get bar => _bar;

  int volumeOf(ArrangerPart part) => _volumes[part]!;
  bool isMuted(ArrangerPart part) => _muted.contains(part);

  /// Every style, those with a band written for them first.
  List<ArrangerStyle> get styles => _styles ??= [
        for (final pattern in _patterns()) ArrangerStyleBuilder.build(pattern),
      ];

  /// The rhythms, in the order they are offered.
  static List<DrumPatternData> _patterns() {
    final all = DrumPatternRegistry.instance.all;
    final written = [
      for (final id in ArrangerBacking.ids)
        ...all.where((pattern) => pattern.id == id),
    ];
    return [...written, ...all.where((p) => !written.contains(p))];
  }

  // ─── Opening ──────────────────────────────────────────────────────────────

  /// Shows the arranger: from now on the left hand gives the chords. The
  /// first time, loads its sounds from [band].
  Future<void> show(BandSynth band) {
    _band = band;
    _isShown = true;
    return _opening ??= _open();
  }

  /// Leaves the arranger's screen. What plays goes on, and so does the left
  /// hand; stopped, the whole keyboard sounds again.
  void hide() {
    _isShown = false;
    _startsWithChord = false;
    _releaseLeft();
  }

  /// Restores what was saved and loads the band.
  Future<void> _open() async {
    await _restore();
    if (styles.isEmpty) return;
    _style ??= styles.first;
    _tempo = _style!.tempo;
    notifyListeners();
    if (!_player.open()) return;
    final synth = await _band!.loadBandSynth();
    if (synth == -1) {
      // Try again the next time the screen opens.
      _opening = null;
      return;
    }
    _synth = synth;
    _player.setSynth(synth);
    for (final part in ArrangerPart.values) {
      _sendVolume(part);
    }
    await _useStyle(_style!);
    _sendChord();
    notifyListeners();
  }

  /// Reads the saved choices.
  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    _split = prefs.getInt(_splitKey) ?? _defaultSplit;
    _leftSounds = prefs.getBool(_leftKey) ?? false;
    final id = prefs.getString(_styleKey);
    _style = styles.where((style) => style.id == id).firstOrNull;
    for (final part in ArrangerPart.values) {
      _volumes[part] = prefs.getInt('$_volumeKey${part.name}') ?? _volumes[part]!;
    }
  }

  // ─── Style, tempo and levels ──────────────────────────────────────────────

  /// Changes to [style]. While playing the tempo stays, so that the dance
  /// floor does not stumble; stopped, it becomes the style's own.
  Future<void> choose(ArrangerStyle style) async {
    _style = style;
    if (!isPlaying) setTempo(style.tempo);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_styleKey, style.id);
    if (isReady) await _useStyle(style);
  }

  /// Gives the band the sounds and notes of [style].
  Future<void> _useStyle(ArrangerStyle style) async {
    for (final MapEntry(key: part, value: sound) in style.sounds.entries) {
      await _band!.setBandSound(_synth, part.channel, sound);
    }
    // Another may have been chosen meanwhile.
    if (style != _style) return;
    _player
      ..load(style)
      ..setTempo(_tempo);
  }

  /// Sets the tempo, in quarter notes per minute.
  void setTempo(double bpm) {
    _tempo = bpm.clamp(minTempo, maxTempo).roundToDouble();
    if (isReady) _player.setTempo(_tempo);
    notifyListeners();
  }

  /// Takes one tap of the tempo, at [time]: two or more set it.
  void tap(DateTime time) {
    final isNew =
        _taps.isNotEmpty && time.difference(_taps.last).inMilliseconds > 2000;
    if (isNew) _taps.clear();
    _taps.add(time);
    if (_taps.length > 5) _taps.removeAt(0);
    if (_taps.length < 2) return;
    final span = _taps.last.difference(_taps.first).inMicroseconds;
    if (span > 0) setTempo(60e6 * (_taps.length - 1) / span);
  }

  /// Sets the level of [part], from 0 to [maxVolume].
  void setVolume(ArrangerPart part, int volume) {
    _volumes[part] = volume.clamp(0, maxVolume);
    _sendVolume(part);
    notifyListeners();
    unawaited(_saveInt('$_volumeKey${part.name}', _volumes[part]!));
  }

  /// Silences [part], or brings it back.
  void toggleMute(ArrangerPart part) {
    if (!_muted.remove(part)) _muted.add(part);
    _sendVolume(part);
    notifyListeners();
  }

  void _sendVolume(ArrangerPart part) {
    if (!isReady) return;
    _band?.setBandVolume(
        _synth, part.channel, _muted.contains(part) ? 0 : _volumes[part]!);
  }

  static Future<void> _saveInt(String key, int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(key, value);
  }

  // ─── Playing ──────────────────────────────────────────────────────────────

  /// Starts with the variation chosen, or stops at once.
  void startStop() =>
      isPlaying ? stop() : _play(ArrangerSection.main + _main);

  /// Stops at once.
  void stop() {
    if (isReady) _player.stop();
    _startsWithChord = false;
    _read();
  }

  /// Starts with intro [index], or plays it at the next bar.
  void intro(int index) => _play(ArrangerSection.intro + index);

  /// Goes to variation [index]: through its fill while playing, as arranger
  /// keyboards do; stopped, it is the one that will start.
  void variation(int index) {
    _main = index;
    if (isPlaying) {
      _play(ArrangerSection.fill + index);
    } else {
      notifyListeners();
    }
  }

  /// Plays the fill of the variation, and goes back to it.
  void fill() {
    if (isPlaying) _play(ArrangerSection.fill + _main);
  }

  /// Plays the break, and goes back to the variation.
  void breakBar() {
    if (isPlaying) _play(ArrangerSection.breakBar);
  }

  /// Ends the song with ending [index].
  void ending(int index) {
    if (isPlaying) _play(ArrangerSection.ending + index);
  }

  /// Has the rhythm wait for the first chord, or not.
  void toggleStartsWithChord() {
    if (isPlaying) return;
    _startsWithChord = !_startsWithChord;
    notifyListeners();
  }

  void _play(int section) {
    if (!isReady) return;
    _startsWithChord = false;
    _player.play(section, _main);
    _watch ??= Timer.periodic(const Duration(milliseconds: 40), (_) => _read());
    notifyListeners();
  }

  /// Takes note of where the band is, and tells the screen what changed.
  void _read() {
    final section = _player.section, waiting = _player.waiting;
    final style = _style;
    final position = _player.position;
    final bar = style == null ? 0 : position ~/ style.barTicks;
    final beat =
        style == null ? 0 : position % style.barTicks ~/ style.beatTicks;
    final isOver = section == -1 && _section != -1;
    if (isOver) {
      _watch?.cancel();
      _watch = null;
      if (!_isShown) _releaseLeft();
    }
    if (section == _section &&
        waiting == _waiting &&
        bar == _bar &&
        beat == _beat) {
      return;
    }
    _section = section;
    _waiting = waiting;
    _bar = bar;
    _beat = beat;
    notifyListeners();
  }

  // ─── The left hand ────────────────────────────────────────────────────────

  /// Whether the left hand gives chords now.
  bool get _isListening => _followsLeft && (_isShown || isPlaying);

  /// Turns the chords of the left hand on or off.
  void toggleFollowsLeft() {
    _followsLeft = !_followsLeft;
    if (!_followsLeft) _releaseLeft();
    notifyListeners();
  }

  /// Has the left hand sound along, or only give the chord.
  void toggleLeftSounds() {
    _leftSounds = !_leftSounds;
    notifyListeners();
    unawaited(SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool(_leftKey, _leftSounds)));
  }

  /// Makes [key] the lowest of the right hand.
  void setSplit(int key) {
    _split = key.clamp(24, 96);
    _releaseLeft();
    notifyListeners();
    unawaited(_saveInt(_splitKey, _split));
  }

  /// Sets how many semitones the instruments are transposed by, which the
  /// band follows.
  void setTranspose(int semitones) {
    if (semitones == _transpose) return;
    _transpose = semitones;
    _sendChord();
  }

  void _releaseLeft() => _leftKeys.clear();

  /// Takes a message of a keyboard: [command] is its status without the
  /// channel. Returns whether the key belongs to the arranger and must not
  /// sound.
  bool takeKey(int command, int key, int velocity) {
    if (command != 0x90 && command != 0x80) return false;
    if (command == 0x80 || velocity == 0) {
      _leftKeys.remove(key);
      return _silencedKeys.remove(key);
    }
    if (!_isListening || key >= _split) return false;
    _leftKeys.add(key);
    _hearChord();
    if (_leftSounds) return false;
    _silencedKeys.add(key);
    return true;
  }

  /// Follows the chord the left hand now holds, which starts the rhythm if
  /// it was waiting. The last one stays when the hand is lifted.
  void _hearChord() {
    final chord = HeldChord.fromKeys(_leftKeys);
    if (chord == null) return;
    if (chord != _chord) {
      _chord = chord;
      _sendChord();
      notifyListeners();
    }
    if (_startsWithChord) _play(ArrangerSection.main + _main);
  }

  void _sendChord() {
    final chord = _chord;
    if (isReady && chord != null) _player.setChord(chord.transposed(_transpose));
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }
}
