import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/keyboard_mix.dart';
import '../models/song_stem.dart';
import 'song_analyser.dart';
import 'song_audio.dart';
import 'song_library.dart';
import 'song_player.dart';
import 'stem_engine.dart';

/// What the separator is doing.
enum StemStage {
  /// Converting the song for it.
  preparing,

  /// Splitting the song, which takes some minutes.
  separating,

  /// Converting the instruments for the player.
  finishing,
}

/// How a separation ended.
enum StemResult { done, cancelled, failed }

/// Splits songs into their instruments, one at a time, while the player plays
/// and the instruments are played.
class StemSeparator extends ChangeNotifier {
  /// Creates a separator for the songs of [player]; tests give their own
  /// engine.
  StemSeparator({
    SongPlayer? player,
    SongAudio? audio,
    StemEngine engine = const StemEngine(),
  })  : _player = player,
        _audio = audio ?? SongAudio(),
        _engine = engine;

  /// The app's own instance.
  static StemSeparator instance = StemSeparator();

  /// Rate of the songs the network was trained on.
  static const int _networkRate = 44100;

  final SongPlayer? _player;
  final SongAudio _audio;
  final StemEngine _engine;

  SongPlayer get _songs => _player ?? SongPlayer.instance;
  SongLibrary get _library => _songs.library;

  static const String _gentleKey = 'song_split_gently';

  /// Songs still to be split, in order.
  final List<String> _queue = [];

  String? _songId;
  StemStage _stage = StemStage.preparing;
  double _progress = 0;

  /// Runs since the first window of the song.
  final Stopwatch _elapsed = Stopwatch();
  bool _isCancelled = false;

  /// Whether songs can be split on this device.
  bool get isSupported => _engine.isSupported;

  /// Id of the song being split, or null.
  String? get songId => _songId;
  bool get isBusy => _songId != null;
  StemStage get stage => _stage;

  /// Whether the song [id] waits for its turn.
  bool isWaiting(String id) => _queue.contains(id);

  /// Whether songs are split with less heat, over a longer time.
  Future<bool> isGentle() async =>
      (await SharedPreferences.getInstance()).getBool(_gentleKey) ?? false;

  /// Chooses between speed and a cool phone, from the next song on.
  Future<void> setGentle(bool isGentle) async =>
      (await SharedPreferences.getInstance()).setBool(_gentleKey, isGentle);

  /// Splits the songs [ids] one after the other, when their turn comes.
  void enqueue(Iterable<String> ids) {
    _queue.addAll(
      ids.where((id) => id != _songId && !isWaiting(id)).toList(),
    );
    notifyListeners();
    _startNext();
  }

  /// Takes the song [id] out of those that wait.
  void dequeue(String id) {
    if (_queue.remove(id)) notifyListeners();
  }

  /// Splits the first song that waits, unless one is being split.
  void _startNext() {
    if (isBusy || _queue.isEmpty) return;
    unawaited(separate(_queue.removeAt(0)));
  }

  /// How far the stage is, from 0 to 1.
  double get progress => _progress;

  /// How long the separation still takes at the pace so far, or null while
  /// that is not known.
  Duration? get timeLeft {
    if (_stage != StemStage.separating || _progress <= 0) return null;
    return _elapsed.elapsed * ((1 - _progress) / _progress);
  }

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
      _startNext();
    }
  }

  /// Every stage in turn, in the folder [work], which becomes the song's own
  /// only once all is there.
  Future<StemResult> _run(String id, Directory work) async {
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
      song: song,
      outputs: SongStem.networkOrder.map(raw).toList(),
      isGentle: await isGentle(),
      onProgress: (progress) {
        // Reading the network, before that, says nothing of the pace.
        if (progress == 0) _elapsed.reset();
        _advance(progress);
      },
    );
    if (!isDone || _isCancelled) return StemResult.cancelled;

    _enter(StemStage.finishing);
    await File(song).delete();
    for (final stem in SongStem.values) {
      if (!await _audio.pack(raw(stem), _packed(work, stem))) {
        return StemResult.failed;
      }
      await File(raw(stem)).delete();
      _advance((stem.index + 1) / SongStem.values.length);
    }
    return _keep(id, work);
  }

  /// The packed file of [stem] in [folder].
  static String _packed(Directory folder, SongStem stem) =>
      p.join(folder.path, '${stem.name}${SongAudio.packedExtension}');

  /// Packs the instruments of songs split when they were still kept as WAVs:
  /// they take ten times the room.
  Future<void> packOldSongs() async {
    if (!isSupported) return;
    for (final song in _library.songsOn(SongLibrary.all)) {
      if (song.stems != null) await _packOld(song.id);
    }
  }

  Future<void> _packOld(String id) async {
    final folder = await _library.stemFolder(id);
    for (final stem in SongStem.values) {
      final old = File(p.join(folder.path, '${stem.name}.wav'));
      if (!old.existsSync()) continue;
      final target = _packed(folder, stem);
      final draft = '$target.part';
      if (!await _audio.pack(old.path, draft)) return;
      await File(draft).rename(target);
      // One that is playing stays readable until it is closed.
      await old.delete();
    }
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
    unawaited(SongAnalyser.instance.refresh(id));
    return StemResult.done;
  }

  void _enter(StemStage stage) {
    _stage = stage;
    _progress = 0;
    _elapsed
      ..reset()
      ..start();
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
