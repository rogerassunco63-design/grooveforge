import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/keyboard_mix.dart';
import '../models/song_stem.dart';
import 'song_audio.dart';
import 'song_library.dart';
import 'song_player.dart';
import 'stem_engine.dart';
import 'stem_model.dart';

/// What the separator is doing.
enum StemStage {
  /// Downloading the network, the first time only.
  downloading,

  /// Converting the song for it.
  preparing,

  /// Splitting the song, which takes about as long as playing it.
  separating,

  /// Converting the instruments for the player.
  finishing,
}

/// How a separation ended.
enum StemResult { done, cancelled, noNetwork, failed }

/// Splits songs into their instruments, one at a time, while the player plays
/// and the instruments are played.
class StemSeparator extends ChangeNotifier {
  /// Creates a separator for the songs of [player]; tests give their own
  /// engine and network.
  StemSeparator({
    SongPlayer? player,
    SongAudio? audio,
    StemEngine engine = const StemEngine(),
    Future<String?> Function(
      StemModel model,
      ValueChanged<double> onProgress,
      ValueGetter<bool> isCancelled,
    )? fetch,
  })  : _player = player,
        _audio = audio ?? SongAudio(),
        _engine = engine,
        _fetch = fetch ?? _download;

  /// The app's own instance.
  static StemSeparator instance = StemSeparator();

  /// Rate of the songs the network was trained on.
  static const int _networkRate = 44100;

  final SongPlayer? _player;
  final SongAudio _audio;
  final StemEngine _engine;
  final Future<String?> Function(
    StemModel,
    ValueChanged<double>,
    ValueGetter<bool>,
  ) _fetch;

  static Future<String?> _download(
    StemModel model,
    ValueChanged<double> onProgress,
    ValueGetter<bool> isCancelled,
  ) =>
      model.fetch(onProgress: onProgress, isCancelled: isCancelled);

  SongPlayer get _songs => _player ?? SongPlayer.instance;
  SongLibrary get _library => _songs.library;

  String? _songId;
  StemStage _stage = StemStage.preparing;
  double _progress = 0;
  bool _isCancelled = false;

  /// Whether songs can be split on this device.
  bool get isSupported => _engine.isSupported;

  /// Id of the song being split, or null.
  String? get songId => _songId;
  bool get isBusy => _songId != null;
  StemStage get stage => _stage;

  /// How far the stage is, from 0 to 1.
  double get progress => _progress;

  /// Whether the network has yet to be downloaded.
  Future<bool> needsDownload() async => !await (await _model()).isPresent();

  Future<StemModel> _model() async =>
      StemModel.forMemory(await _engine.totalMemory());

  /// Stops the separation under way.
  void cancel() {
    if (!isBusy) return;
    _isCancelled = true;
    if (_stage == StemStage.separating) _engine.cancel();
  }

  /// Splits the song [id]. Only one at a time: with another under way, it is
  /// refused as cancelled.
  Future<StemResult> separate(String id) async {
    if (isBusy || _library[id] == null) return StemResult.cancelled;
    _songId = id;
    _isCancelled = false;
    final work = Directory('${(await _library.stemFolder(id)).path}.partial');
    try {
      return await _run(id, work);
    } on SocketException {
      return StemResult.noNetwork;
    } on HttpException {
      return StemResult.noNetwork;
    } on IOException catch (error) {
      debugPrint('StemSeparator: $error');
      return StemResult.failed;
    } on PlatformException catch (error) {
      debugPrint('StemSeparator: $error');
      return StemResult.failed;
    } finally {
      if (work.existsSync()) await work.delete(recursive: true);
      _songId = null;
      notifyListeners();
    }
  }

  /// Every stage in turn, in the folder [work], which becomes the song's own
  /// only once all is there.
  Future<StemResult> _run(String id, Directory work) async {
    _enter(StemStage.downloading);
    final model = await _fetch(await _model(), _advance, () => _isCancelled);
    if (model == null || _isCancelled) return StemResult.cancelled;

    _enter(StemStage.preparing);
    if (work.existsSync()) await work.delete(recursive: true);
    await work.create(recursive: true);
    final song = p.join(work.path, 'song.wav');
    final source = await _library.pathOf(_library[id]!);
    if (!await _audio.decode(source, song, _networkRate)) {
      return StemResult.failed;
    }
    if (_isCancelled) return StemResult.cancelled;

    _enter(StemStage.separating);
    String raw(SongStem stem) => p.join(work.path, '${stem.name}-raw.wav');
    final isDone = await _engine.separate(
      model: model,
      song: song,
      outputs: SongStem.networkOrder.map(raw).toList(),
      onProgress: _advance,
    );
    if (!isDone || _isCancelled) return StemResult.cancelled;

    _enter(StemStage.finishing);
    await File(song).delete();
    for (final stem in SongStem.values) {
      final target = p.join(work.path, '${stem.name}.wav');
      if (!await _audio.decode(raw(stem), target, SongLibrary.stemRate)) {
        return StemResult.failed;
      }
      await File(raw(stem)).delete();
      _advance((stem.index + 1) / SongStem.values.length);
    }
    return _keep(id, work);
  }

  /// Gives the song its instruments, and has the player use them at once.
  Future<StemResult> _keep(String id, Directory work) async {
    final folder = await _library.stemFolder(id);
    if (folder.existsSync()) await folder.delete(recursive: true);
    // Looked up again: it may have been changed, or deleted, meanwhile.
    final song = _library[id];
    if (song == null) return StemResult.cancelled;
    await work.rename(folder.path);
    _library.update(song.copyWith(
      stems: {for (final stem in SongStem.values) stem: const KeyboardMix()},
    ));
    if (_songs.song?.id == id) await _songs.reopen();
    return StemResult.done;
  }

  void _enter(StemStage stage) {
    _stage = stage;
    _progress = 0;
    notifyListeners();
  }

  void _advance(double progress) {
    // A download reports thousands of times: only whole percents are shown.
    final isSeen = (progress * 100).floor() != (_progress * 100).floor();
    _progress = progress;
    if (isSeen) notifyListeners();
  }

  /// Makes the song [id] whole again and frees the room.
  Future<void> discard(String id) async {
    await _library.removeStems(id);
    // Until then it plays on: files that are open stay readable.
    if (_songs.song?.id == id) await _songs.reopen();
  }
}
