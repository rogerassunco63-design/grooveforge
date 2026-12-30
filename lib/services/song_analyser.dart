import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/song.dart';
import '../models/song_analysis.dart';
import '../models/song_stem.dart';
import 'downloaded_model.dart';
import 'song_analysis_engine.dart';
import 'song_audio.dart';
import 'song_hearing.dart';
import 'song_library.dart';

/// What the analyser is doing, or how it last ended.
enum AnalysisState {
  idle,

  /// Downloading the networks, the first time only.
  downloading,

  /// Listening to the song, for some seconds.
  listening,

  /// The networks could not be downloaded.
  noNetwork,
  failed,
}

/// Finds the beats, the chords and the key of songs, and keeps them.
class SongAnalyser extends ChangeNotifier {
  /// Creates an analyser of the songs of [library]; tests give their own
  /// engine and networks.
  SongAnalyser({
    SongLibrary? library,
    SongAudio? audio,
    SongAnalysisEngine engine = const SongAnalysisEngine(),
    Future<String> Function(DownloadedModel model)? fetch,
    Future<bool> Function(DownloadedModel model)? isPresent,
  })  : _library = library ?? SongLibrary.instance,
        _audio = audio ?? SongAudio(),
        _engine = engine,
        _fetch = fetch ?? _download,
        _isPresent = isPresent ?? ((model) => model.isPresent());

  /// The app's own instance.
  static SongAnalyser instance = SongAnalyser();

  final SongLibrary _library;
  final SongAudio _audio;
  final SongAnalysisEngine _engine;
  final Future<String> Function(DownloadedModel) _fetch;
  final Future<bool> Function(DownloadedModel) _isPresent;

  static Future<String> _download(DownloadedModel model) async =>
      // Never null: that is for one that is cancelled.
      (await model.fetch(onProgress: (_) {}, isCancelled: () => false))!;

  /// What is known of each song asked about; null while it is being read, and
  /// for those never listened to.
  final Map<String, SongAnalysis?> _known = {};

  static const String _levelKey = 'song_chord_level';
  ChordLevel _level = ChordLevel.advanced;

  /// How much of the chords is shown, everywhere.
  ChordLevel get level => _level;

  /// Shows the chords at [level], from now on.
  Future<void> setLevel(ChordLevel level) async {
    _level = level;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_levelKey, level.name);
  }

  /// Reads the level chosen last.
  Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final level = ChordLevel.values.asNameMap()[prefs.getString(_levelKey)];
    if (level == null || level == _level) return;
    _level = level;
    notifyListeners();
  }

  AnalysisState _state = AnalysisState.idle;
  String? _songId;

  /// Whether songs can be listened to on this device.
  bool get isSupported => _engine.isSupported;

  /// Whether a song is being listened to.
  bool get isBusy =>
      _state == AnalysisState.downloading || _state == AnalysisState.listening;

  /// What is happening to the song [id], or how it last ended.
  AnalysisState stateOf(String id) =>
      id == _songId ? _state : AnalysisState.idle;

  /// What was found in [song], or null when it was not listened to yet. The
  /// first time, it is read from storage, and listeners are told.
  SongAnalysis? of(Song? song) {
    if (song == null) return null;
    if (!_known.containsKey(song.id)) load(song.id);
    return _known[song.id];
  }

  /// Reads what was found in the song [id], if anything was.
  Future<void> load(String id) async {
    if (_known[id] != null) return;
    _known[id] = null;
    final file = await _library.analysisFile(id);
    if (!file.existsSync()) return;
    try {
      final json =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      if (json['version'] != SongAnalysis.version) return;
      _known[id] = SongAnalysis.fromJson(json);
      notifyListeners();
    } catch (error) {
      debugPrint('SongAnalyser: damaged file: $error');
    }
  }

  /// Reads what was found in the song [id] or, if nothing was yet, listens to
  /// it, once the networks are on the device: downloading them is asked for by
  /// opening the chords.
  Future<void> prepare(String id) async {
    await load(id);
    if (_known[id] == null && await _isReady()) await analyse(id);
  }

  /// Listens to the song [id] again, now that it was split: its bass is then
  /// heard on its own.
  Future<void> refresh(String id) async {
    if (await _isReady()) await analyse(id);
  }

  Future<bool> _isReady() async =>
      isSupported &&
      await _isPresent(SongAnalysisEngine.beatModel) &&
      await _isPresent(SongAnalysisEngine.chordModel);

  /// Listens to the song [id]. Only one at a time: with another under way, it
  /// does nothing.
  Future<void> analyse(String id) async {
    final song = _library[id];
    if (isBusy || song == null) return;
    _songId = id;
    try {
      _known[id] = await _listen(song);
      _enter(AnalysisState.idle);
    } on SocketException {
      _enter(AnalysisState.noNetwork);
    } on HttpException {
      _enter(AnalysisState.noNetwork);
    } catch (error) {
      debugPrint('SongAnalyser: $error');
      _enter(AnalysisState.failed);
    }
  }

  /// Everything from the song's file to the analysis, which it saves.
  Future<SongAnalysis> _listen(Song song) async {
    _enter(AnalysisState.downloading);
    final beats = await _fetch(SongAnalysisEngine.beatModel);
    final chords = await _fetch(SongAnalysisEngine.chordModel);

    _enter(AnalysisState.listening);
    final file = await _library.analysisFile(song.id);
    final wav = File('${file.path}.wav');
    final bass = File('${file.path}.bass.wav');
    try {
      final source = await _library.pathOf(song);
      const rate = SongAnalysisEngine.rate;
      if (!await _audio.decode(source, wav.path, rate, channels: 1)) {
        throw const FileSystemException('cannot read the song');
      }
      final hasBass = await _decodeBass(song, bass.path);
      final hearing = await _engine.listen(
        beats: beats,
        chords: chords,
        song: wav.path,
        bassTrack: hasBass ? bass.path : null,
      );
      final analysis = await _read(hearing);
      // It may have been deleted meanwhile, and its file with it.
      if (_library[song.id] != null) {
        await file.writeAsString(jsonEncode(analysis.toJson()));
      }
      return analysis;
    } finally {
      for (final temporary in [wav, bass]) {
        if (temporary.existsSync()) await temporary.delete();
      }
    }
  }

  /// Converts the bass of [song] into [target], if the song was split.
  Future<bool> _decodeBass(Song song, String target) async {
    if (song.stems == null) return false;
    final track = (await _library.stemPaths(song))[SongStem.bass.index];
    const rate = SongAnalysisEngine.rate;
    return _audio.decode(track, target, rate, channels: 1);
  }

  /// Makes sense of [hearing] away from the interface. Static, or the closure
  /// would take all of the analyser along.
  static Future<SongAnalysis> _read(SongHearing hearing) =>
      Isolate.run(hearing.read);

  void _enter(AnalysisState state) {
    _state = state;
    notifyListeners();
  }
}
