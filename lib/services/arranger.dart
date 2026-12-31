import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/arranger_style.dart';
import '../models/drum_piece.dart';
import '../models/drum_pattern_data.dart';
import '../models/held_chord.dart';
import 'arranger_backing.dart';
import 'arranger_library.dart';
import 'arranger_player.dart';
import 'arranger_style_builder.dart';
import 'drum_pattern_registry.dart';

/// The synth the band of the arranger plays on, given by the audio engine.
abstract interface class BandSynth {
  /// Loads a synth for the band, on the soundfont at [path] or the app's own,
  /// and returns its id, or -1.
  Future<int> loadBandSynth([String? path]);

  /// Lets go of the synth [id].
  Future<void> unloadBandSynth(int id);

  /// Strikes [key] on [channel] of the synth [id] once, to hear what it is.
  void strikeBand(int id, int channel, int key);

  /// Puts [sound] on [channel] of the synth [id].
  Future<void> setBandSound(int id, int channel, BandSound sound);

  /// Sets the level and stereo place of [channel] of the synth [id], each from
  /// 0 to 127.
  void setBandLevel(int id, int channel, {required int volume, int pan = 64});
}

/// The arranger: a rhythm with its band, started and led by the player's
/// left hand, as on an arranger keyboard.
///
/// One for the whole app, so it goes on while another screen is open.
class Arranger extends ChangeNotifier {
  /// Creates an arranger playing through [player], for tests.
  @visibleForTesting
  Arranger(this._player, {ArrangerLibrary? library})
      : _library = library ?? ArrangerLibrary();

  /// The app's own.
  static final Arranger instance = Arranger(ArrangerPlayer());

  final ArrangerPlayer _player;
  final ArrangerLibrary _library;

  static const String _styleKey = 'arranger_style';
  static const String _splitKey = 'arranger_split';
  static const String _leftKey = 'arranger_left_sounds';
  static const String _volumeKey = 'arranger_volume_';

  /// Loudest a part can be, the top of a MIDI volume.
  static const int maxVolume = 127;

  static const double minTempo = 30;
  static const double maxTempo = 240;

  /// Keys below this one are the left hand's, unless changed: F sharp 3, as
  /// arranger keyboards leave the factory.
  static const int _defaultSplit = 54;

  BandSynth? _band;
  int _synth = -1;

  /// The synths loaded, by the soundfont they play: the app's own is null.
  final Map<String?, int> _synths = {};
  Future<void>? _opening;
  Timer? _watch;

  /// Levels of the parts in the app's own styles, unless changed.
  static const Map<ArrangerPart, int> _ownVolumes = {
    ArrangerPart.drums: 100,
    ArrangerPart.bass: 100,
    ArrangerPart.chords: 78,
    ArrangerPart.picking: 70,
    ArrangerPart.pad: 60,
  };

  /// And in an imported one, which was balanced by its author.
  static const int _importedVolume = 100;

  final Map<ArrangerPart, int> _volumes = {};
  final Set<ArrangerPart> _muted = {};

  /// Levels of the drums moved from as recorded, by their id, in percent.
  final Map<String, int> _drumLevels = {};
  List<DrumPiece>? _pieces;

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
  List<ArrangerStyle>? _ownStyles;
  List<StylePack> _packs = [];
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

  int volumeOf(ArrangerPart part) => _volumes[part] ?? _importedVolume;
  bool isMuted(ArrangerPart part) => _muted.contains(part);

  /// What the player imported, file by file.
  List<StylePack> get packs => _packs;

  /// Every style, the player's own first.
  List<ArrangerStyle> get styles =>
      [for (final pack in _packs) ...pack.styles, ...ownStyles];

  /// The app's styles, those with a band written for them first.
  List<ArrangerStyle> get ownStyles => _ownStyles ??= [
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
    if (_style == null) return;
    _tempo = _style!.tempo;
    notifyListeners();
    if (!_player.open()) return;
    await _useStyle(_style!);
    if (!isReady) {
      // Try again the next time the screen opens.
      _opening = null;
      return;
    }
    _sendChord();
    notifyListeners();
  }

  /// Reads the saved choices.
  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    _split = prefs.getInt(_splitKey) ?? _defaultSplit;
    _leftSounds = prefs.getBool(_leftKey) ?? false;
    _packs = await _library.load();
    final id = prefs.getString(_styleKey);
    _style = styles.where((style) => style.id == id).firstOrNull ??
        styles.firstOrNull;
    _restoreVolumes(prefs);
  }

  /// Reads the levels of the style chosen: an imported one has its own.
  void _restoreVolumes(SharedPreferences prefs) {
    _muted.clear();
    _pieces = null;
    _drumLevels.clear();
    for (final piece in pieces) {
      final level = prefs.getInt(_drumKeyOf(piece));
      if (level != null) _drumLevels[piece.id] = level;
    }
    for (final part in ArrangerPart.values) {
      _volumes[part] = prefs.getInt(_volumeKeyOf(part)) ??
          (_isImported ? _importedVolume : _ownVolumes[part]) ??
          _importedVolume;
    }
  }

  bool get _isImported => _style?.isImported ?? false;

  /// Where the level of [part] is saved.
  String _volumeKeyOf(ArrangerPart part) => _isImported
      ? '$_volumeKey${_style!.id}_${part.name}'
      : '$_volumeKey${part.name}';

  // ─── Imported styles ──────────────────────────────────────────────────────

  /// Brings in the styles of the file at [path] and chooses the first. Throws
  /// a StyleImportException when the file cannot be used.
  Future<StylePack> import(String path) async {
    final pack = await _library.import(path);
    // Replaced: what was loaded of the old one is no longer right.
    await _forgetSounds(pack);
    _packs = [
      for (final other in _packs)
        if (other.folder != pack.folder) other,
      pack,
    ]..sort((a, b) => a.name.compareTo(b.name));
    await choose(pack.styles.first);
    return pack;
  }

  /// Deletes [pack] from the app.
  Future<void> removePack(StylePack pack) async {
    _packs = [
      for (final other in _packs)
        if (other != pack) other,
    ];
    if (pack.styles.contains(_style)) {
      stop();
      if (styles.isNotEmpty) await choose(styles.first);
    }
    await _forgetSounds(pack);
    await _library.delete(pack);
    notifyListeners();
  }

  /// Unloads the sounds of [pack].
  Future<void> _forgetSounds(StylePack pack) async {
    for (final path in {for (final style in pack.styles) style.soundfont}) {
      final synth = path == null ? null : _synths.remove(path);
      if (synth != null) await _band?.unloadBandSynth(synth);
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
    if (style != _style) return;
    _restoreVolumes(prefs);
    if (_band != null) await _useStyle(style);
    notifyListeners();
  }

  /// Gives the band the sounds and notes of [style].
  Future<void> _useStyle(ArrangerStyle style) async {
    final synth = await _synthFor(style.soundfont);
    if (synth == -1 || style != _style) return;
    for (final (channel, voice) in style.voices.indexed) {
      await _band!.setBandSound(synth, channel, voice.sound);
    }
    // Another may have been chosen meanwhile.
    if (style != _style) return;
    _synth = synth;
    style.parts.forEach(_sendVolume);
    _player
      ..load(style, synth)
      ..setTempo(_tempo);
    pieces.forEach(_sendPiece);
  }

  /// The synth that plays [soundfont], loaded if needed. Of the imported ones
  /// only the last two stay: the one playing and the one to come.
  Future<int> _synthFor(String? soundfont) async {
    final known = _synths.remove(soundfont);
    if (known != null) return _synths[soundfont] = known;
    final synth = await _band!.loadBandSynth(soundfont);
    if (synth == -1) return -1;
    _synths[soundfont] = synth;
    final imported = _synths.keys.nonNulls.toList();
    if (imported.length > 2) {
      await _band!.unloadBandSynth(_synths.remove(imported.first)!);
    }
    return synth;
  }

  /// Sets the tempo, in quarter notes per minute.
  void setTempo(double bpm) {
    _tempo = bpm.clamp(minTempo, maxTempo).roundToDouble();
    if (isReady) _player.setTempo(_tempo);
    notifyListeners();
  }

  /// Takes one tap of the tempo, at [time]: three or more set it.
  void tap(DateTime time) {
    final isNew =
        _taps.isNotEmpty && time.difference(_taps.last).inMilliseconds > 2000;
    if (isNew) _taps.clear();
    _taps.add(time);
    if (_taps.length > 5) _taps.removeAt(0);
    // Two could be a slip of the finger.
    if (_taps.length < 3) return;
    final span = _taps.last.difference(_taps.first).inMicroseconds;
    if (span > 0) setTempo(60e6 * (_taps.length - 1) / span);
  }

  /// Sets the level of [part], from 0 to [maxVolume].
  void setVolume(ArrangerPart part, int volume) {
    _volumes[part] = volume.clamp(0, maxVolume);
    _sendVolume(part);
    notifyListeners();
    unawaited(_saveInt(_volumeKeyOf(part), _volumes[part]!));
  }

  // ─── The drums, one by one ────────────────────────────────────────────────

  /// The drums and percussion that the style plays, each with its own level.
  List<DrumPiece> get pieces =>
      _pieces ??= _style == null ? const [] : DrumPiece.of(_style!);

  /// The level of [piece], in percent: 100 as the style has it.
  int levelOf(DrumPiece piece) => _drumLevels[piece.id] ?? 100;

  /// Sets the level of [piece], from 0 to [DrumPiece.maxLevel].
  void setLevel(DrumPiece piece, int level) {
    _drumLevels[piece.id] = level.clamp(0, DrumPiece.maxLevel);
    if (isReady) _sendPiece(piece);
    notifyListeners();
    unawaited(_saveInt(_drumKeyOf(piece), _drumLevels[piece.id]!));
  }

  /// Brings every drum back to as the style has it.
  void resetLevels() {
    for (final piece in pieces) {
      if (levelOf(piece) != 100) setLevel(piece, 100);
    }
  }

  /// Plays [piece] once, so the player knows which drum it is.
  void strike(DrumPiece piece) {
    if (isReady) _band?.strikeBand(_synth, piece.voices.first, piece.keys.first);
  }

  String _drumKeyOf(DrumPiece piece) =>
      'arranger_drum_${_style!.id}_${piece.id}';

  void _sendPiece(DrumPiece piece) {
    // What is heard goes with the square of the velocity.
    final percent = (100 * math.sqrt(levelOf(piece) / 100)).round();
    for (final voice in piece.voices) {
      for (final key in piece.keys) {
        _player.setKey(voice, key, percent);
      }
    }
  }

  /// Silences [part], or brings it back.
  void toggleMute(ArrangerPart part) {
    if (!_muted.remove(part)) _muted.add(part);
    _sendVolume(part);
    notifyListeners();
  }

  void _sendVolume(ArrangerPart part) {
    final style = _style;
    if (!isReady || style == null) return;
    final level = _muted.contains(part) ? 0 : volumeOf(part);
    for (final (channel, voice) in style.voices.indexed) {
      if (voice.part != part) continue;
      _band?.setBandLevel(
        _synth,
        channel,
        volume: _isImported
            ? (voice.volume * level / _importedVolume).round().clamp(0, 127)
            : level,
        pan: voice.pan,
      );
    }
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

  /// Whether the style has the [ArrangerSection] [section].
  bool has(int section) => _style?.sections.containsKey(section) ?? false;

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
