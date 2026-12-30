import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/keyboard_mix.dart';
import '../models/song.dart';
import '../models/song_stem.dart';
import 'song_audio.dart';
import 'song_cache.dart';
import 'song_library.dart';

/// What happens when a song is over.
enum SongEnd {
  /// It stops: on stage, nothing should start by itself.
  stop,

  /// It starts again.
  repeat,

  /// The next one of the list plays.
  next,
}

/// Plays the songs of the library under the instruments.
///
/// One for the whole app rather than for its screen: a song goes on while the
/// player changes sounds or moves faders.
class SongPlayer extends ChangeNotifier {
  /// Creates a player of [library] on [audio]; tests give their own.
  SongPlayer({SongLibrary? library, SongAudio? audio, SongCache? cache})
      : library = library ?? SongLibrary.instance,
        _audio = audio ?? SongAudio() {
    _cache = cache ?? SongCache(this.library, _audio);
  }

  /// The app's own instance.
  static SongPlayer instance = SongPlayer();

  static const String _volumeKey = 'player_volume';
  static const String _endKey = 'player_end';

  /// The level at which a song sounds as it was recorded, out of 127: like the
  /// parts of the mixer, with some room above.
  static const int defaultVolume = 100;

  /// How far the back and forward buttons go.
  static const Duration skip = Duration(seconds: 10);

  /// Songs to choose from.
  final SongLibrary library;
  final SongAudio _audio;
  late final SongCache _cache;

  /// How far the song is, for the screen. Apart from the rest, as it changes
  /// ten times a second.
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);

  String? _songId;
  List<String> _queue = const [];
  int _rate = 48000;
  int _volume = defaultVolume;
  SongEnd _end = SongEnd.stop;
  bool _isOpening = false;

  /// Counts the songs asked for, so that a slow one does not start over the
  /// one asked for after it.
  int _request = 0;
  Timer? _timer;

  /// Whether songs can be played on this device.
  bool get isSupported => _audio.isSupported;

  /// The song open, or being opened.
  Song? get song => library[_songId];

  /// Whether a song is being prepared, which takes a few seconds the first
  /// time.
  bool get isOpening => _isOpening;

  bool get isPlaying => _timer != null;

  /// Level of the songs, 0–127, apart from the instruments'.
  int get volume => _volume;

  /// What happens when a song is over.
  SongEnd get end => _end;

  /// Reads the library and the saved settings.
  Future<void> load() async {
    await library.load();
    final prefs = await SharedPreferences.getInstance();
    _volume = prefs.getInt(_volumeKey) ?? defaultVolume;
    _end = SongEnd.values.asNameMap()[prefs.getString(_endKey)] ?? SongEnd.stop;
    notifyListeners();
  }

  // ─── Choosing ─────────────────────────────────────────────────────────────

  /// Plays the song [id], followed by the others of [queue]. Returns whether
  /// it could be read.
  Future<bool> playSong(String id, {List<String>? queue}) {
    _queue = queue ?? _queue;
    return _open(id, from: Duration.zero, plays: true);
  }

  /// Opens the song again from where it is: it was split into instruments, or
  /// made whole.
  Future<void> reopen() async {
    final id = _songId;
    if (id == null || _isOpening) return;
    await _open(id, from: position.value, plays: isPlaying);
  }

  /// Opens the song [id] at [from], and plays it if [plays]. Returns whether
  /// it could be read.
  Future<bool> _open(
    String id, {
    required Duration from,
    required bool plays,
  }) async {
    final song = library[id];
    if (song == null) return false;
    final request = ++_request;
    _setPlaying(false);
    _songId = id;
    _isOpening = true;
    position.value = from;
    notifyListeners();

    final rate = _audio.sampleRate;
    final tracks = await _cache.tracksOf(song, rate);
    if (request != _request) return true; // Another was asked for since.
    _isOpening = false;
    final frames = tracks == null ? -1 : _audio.open(tracks, rate);
    if (frames <= 0) {
      _songId = null;
      notifyListeners();
      return false;
    }
    _rate = rate;
    // Looked up again: it may have been changed while it was converted.
    final now = library[id]!;
    if ((now.stems == null) != (song.stems == null)) {
      return _open(id, from: from, plays: plays);
    }
    library.update(now.copyWith(length: _durationOf(frames)));
    _applySettings();
    if (from > Duration.zero) seek(from);
    _setPlaying(plays);
    unawaited(_prepareNext(rate));
    return true;
  }

  /// Sends the engine what is set for the song.
  void _applySettings() {
    final song = this.song;
    if (song == null) return;
    _sendVolume();
    _audio.setStretch(song.speed, song.semitones);
    _sendLoop(song);
    _sendStems(song);
  }

  /// Converts the next song ahead of time: between two songs of a show, there
  /// is no time to wait.
  Future<void> _prepareNext(int rate) async {
    final next = _neighbour(1);
    if (next != null) await _cache.tracksOf(next, rate);
  }

  /// The song [step] places from this one in the queue, or null at an end.
  Song? _neighbour(int step) {
    final at = _queue.indexOf(_songId ?? '');
    if (at == -1) return null;
    final wanted = at + step;
    return wanted < 0 ? null : library[_queue.elementAtOrNull(wanted)];
  }

  /// Plays the next song of the queue, if there is one.
  Future<void> next() async {
    final song = _neighbour(1);
    if (song != null) await playSong(song.id);
  }

  /// Goes back to the start of the song or, from there, to the one before.
  Future<void> previous() async {
    final song = _neighbour(-1);
    if (song == null || position.value > const Duration(seconds: 3)) {
      seek(Duration.zero);
      return;
    }
    await playSong(song.id);
  }

  /// Deletes the song [id] from the library, closing it first.
  Future<void> removeSong(String id) async {
    if (id == _songId) close();
    await library.remove(id);
  }

  /// Closes the song.
  void close() {
    _request++;
    _setPlaying(false);
    _audio.close();
    _songId = null;
    _isOpening = false;
    position.value = Duration.zero;
    notifyListeners();
  }

  // ─── Playing ──────────────────────────────────────────────────────────────

  /// Plays or pauses.
  void toggle() {
    if (song == null || _isOpening) return;
    // Headphones or a dongle plugged in since may run at another rate.
    if (!isPlaying && _audio.sampleRate != _rate) {
      playSong(_songId!);
      return;
    }
    _setPlaying(!isPlaying);
  }

  /// Pauses and goes back to the start, or to that of the loop.
  void stop() {
    if (song == null) return;
    _setPlaying(false);
    seek(song!.isLooping ? song!.loopStart! : Duration.zero);
  }

  /// Moves to [place], within the song.
  void seek(Duration place) {
    final song = this.song;
    if (song == null || _isOpening) return;
    final within = place < Duration.zero
        ? Duration.zero
        : (place > song.length ? song.length : place);
    _audio.seek(_framesOf(within));
    position.value = within;
  }

  /// Moves by [step], back when it is negative.
  void seekBy(Duration step) => seek(position.value + step);

  /// Starts or pauses the engine, and following it.
  void _setPlaying(bool plays) {
    _timer?.cancel();
    _timer = null;
    if (plays) {
      _audio.play();
      _timer = Timer.periodic(const Duration(milliseconds: 100), _follow);
    } else if (_songId != null) {
      _audio.pause();
    }
    notifyListeners();
  }

  /// Shows where the song is, and goes on when it is over.
  void _follow(Timer _) {
    position.value = _durationOf(_audio.position);
    if (!_audio.hasEnded) return;
    switch (_end) {
      case SongEnd.repeat:
        seek(Duration.zero);
        _setPlaying(true);
      case SongEnd.next when _neighbour(1) != null:
        next();
      case SongEnd.stop || SongEnd.next:
        stop();
    }
  }

  // ─── Settings ─────────────────────────────────────────────────────────────

  /// Sets and saves the level of the songs, 0–127.
  Future<void> setVolume(int value) async {
    _volume = value.clamp(0, 127);
    _sendVolume();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_volumeKey, _volume);
  }

  /// The level as MIDI instruments take it, a square, so that the song and a
  /// part of the mixer at the same number move alike.
  void _sendVolume() {
    if (_songId == null) return;
    final level = _volume / defaultVolume;
    _audio.setVolume(level * level);
  }

  /// Sets and saves what happens when a song is over.
  Future<void> setEnd(SongEnd value) async {
    _end = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_endKey, value.name);
  }

  /// Sets the speed and transposition of the song, and keeps them with it.
  void setStretch({double? speed, int? semitones}) {
    final song = this.song;
    if (song == null) return;
    final changed = song.copyWith(speed: speed, semitones: semitones);
    library.update(changed);
    _audio.setStretch(changed.speed, changed.semitones);
    notifyListeners();
  }

  /// Has the loop start here. It goes on to its end if that is still after.
  void setLoopStart() {
    final song = this.song;
    if (song == null) return;
    final end = song.loopEnd;
    final start = position.value;
    _setLoop(start, end != null && end > start ? end : null);
  }

  /// Has the loop end here, from its start or that of the song.
  void setLoopEnd() {
    final song = this.song;
    if (song == null) return;
    final start = song.loopStart ?? Duration.zero;
    if (position.value > start) _setLoop(start, position.value);
  }

  /// Ends the loop.
  void clearLoop() => _setLoop(null, null);

  /// Start, end, none: a loop with a single button of a controller.
  void stepLoop() {
    final song = this.song;
    if (song == null) return;
    if (song.isLooping) {
      clearLoop();
    } else if (song.loopStart == null) {
      setLoopStart();
    } else {
      setLoopEnd();
    }
  }

  void _setLoop(Duration? start, Duration? end) {
    final song = this.song;
    if (song == null) return;
    final changed = song.withLoop(start, end);
    library.update(changed);
    _sendLoop(changed);
    notifyListeners();
  }

  void _sendLoop(Song song) => song.isLooping
      ? _audio.setLoop(_framesOf(song.loopStart!), _framesOf(song.loopEnd!))
      : _audio.setLoop(0, 0);

  // ─── Instruments ──────────────────────────────────────────────────────────

  /// Replaces the mix of [stem] with what [change] makes of it.
  void updateStem(SongStem stem, KeyboardMix Function(KeyboardMix mix) change) {
    final stems = song?.stems;
    if (stems == null) return;
    _setStems({...stems, stem: change(stems[stem]!)});
  }

  /// Puts every instrument back as recorded.
  void resetStems() =>
      _setStems({for (final stem in SongStem.values) stem: const KeyboardMix()});

  void _setStems(Map<SongStem, KeyboardMix> stems) {
    final song = this.song;
    if (song == null || song.stems == null) return;
    final changed = song.copyWith(stems: stems);
    library.update(changed);
    _sendStems(changed);
    notifyListeners();
  }

  /// Whether [stem] is heard: not muted, and solo if any is.
  bool isStemAudible(SongStem stem) {
    final stems = song?.stems;
    if (stems == null || stems[stem]!.muted) return false;
    return stems[stem]!.solo || !stems.values.any((mix) => mix.solo);
  }

  /// The loudest moment of [stem] since the last call, for a meter.
  double takeStemPeak(SongStem stem) => _audio.takePeak(stem.index);

  void _sendStems(Song song) {
    final stems = song.stems;
    if (stems == null) return;
    for (final MapEntry(key: stem, value: mix) in stems.entries) {
      final level = isStemAudible(stem) ? mix.volume / defaultVolume : 0.0;
      // Towards one side the other gives way; in the middle both are whole.
      final pan = (mix.pan - KeyboardMix.centrePan) / KeyboardMix.centrePan;
      _audio.setTrack(
        stem.index,
        level * level * (1 - pan).clamp(0.0, 1.0),
        level * level * (1 + pan).clamp(0.0, 1.0),
      );
    }
  }

  int _framesOf(Duration time) =>
      time.inMicroseconds * _rate ~/ Duration.microsecondsPerSecond;

  Duration _durationOf(int frames) =>
      Duration(microseconds: frames * Duration.microsecondsPerSecond ~/ _rate);

  @override
  void dispose() {
    _timer?.cancel();
    position.dispose();
    super.dispose();
  }
}
