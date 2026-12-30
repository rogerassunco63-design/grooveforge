import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';
import '../models/song_stem.dart';
import 'song_audio.dart';
import 'song_library.dart';

/// Songs converted to WAV, which is what the engine plays: an MP3 cannot be
/// jumped into at an exact frame, and decoding it while playing would take
/// processor from the instruments.
///
/// A WAV is some ten times the size of the MP3, so only the last few songs
/// played are kept. Android may clear them too: they are made again.
class SongCache {
  /// Keeps the songs of [_library], converted by [_audio].
  SongCache(this._library, this._audio, {Directory? folder})
      : _folder = folder;

  /// How many songs are kept: a set, so that none has to be waited for.
  static const int _size = 12;

  final SongLibrary _library;
  final SongAudio _audio;
  Directory? _folder;

  /// Conversions under way, by target. The same song asked for twice, as next
  /// and then to be played, is converted once.
  final Map<String, Future<String?>> _underWay = {};

  /// The tracks of [song] as WAVs at [rate]: its instruments if it was split,
  /// or else the song itself. Null when a file cannot be read.
  Future<List<String>?> tracksOf(Song song, int rate) async {
    if (song.stems == null) {
      final whole = await wavOf(song, rate);
      return whole == null ? null : [whole];
    }
    final stems = await _library.stemPaths(song);
    if (rate == SongLibrary.stemRate) return stems;
    final converted = <String>[];
    for (final (index, path) in stems.indexed) {
      final name = '${song.id}-${SongStem.values[index].name}';
      final track = await _convert(path, name, rate);
      if (track == null) return null;
      converted.add(track);
    }
    return converted;
  }

  /// The path of [song], whole, as a WAV at [rate], converting it if needed,
  /// or null when its file cannot be read.
  Future<String?> wavOf(Song song, int rate) async =>
      _convert(await _library.pathOf(song), song.id, rate);

  /// The path of [source] as a WAV at [rate], kept under [name].
  Future<String?> _convert(String source, String name, int rate) async {
    final folder = _folder ??=
        Directory(p.join((await getTemporaryDirectory()).path, 'songs'));
    await folder.create(recursive: true);
    final target = p.join(folder.path, '$name-$rate.wav');
    // The block matters: remove() returns the future being waited for.
    return _underWay[target] ??= _make(source, target, rate).whenComplete(() {
      _underWay.remove(target);
    });
  }

  Future<String?> _make(String source, String target, int rate) async {
    final file = File(target);
    if (file.existsSync()) {
      // Marks it as used, for _trim.
      await file.setLastModified(DateTime.now());
      return target;
    }
    final draft = '$target.part';
    if (!await _audio.decode(source, draft, rate)) return null;
    await File(draft).rename(target);
    await _trim();
    return target;
  }

  /// Deletes the songs not used for longest, beyond [_size]. One still being
  /// played goes on playing: its file is open.
  Future<void> _trim() async {
    final files = [
      for (final entity in _folder!.listSync())
        if (entity is File && entity.path.endsWith('.wav')) entity,
    ]..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    for (final old in files.skip(_size)) {
      await old.delete();
    }
  }
}
