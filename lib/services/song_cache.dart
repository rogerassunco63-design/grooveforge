import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';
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

  /// The path of [song] as a WAV at [rate], converting it if needed, or null
  /// when its file cannot be read.
  Future<String?> wavOf(Song song, int rate) async {
    final folder = _folder ??=
        Directory(p.join((await getTemporaryDirectory()).path, 'songs'));
    await folder.create(recursive: true);
    final target = p.join(folder.path, '${song.id}-$rate.wav');
    // The block matters: remove() returns the future being waited for.
    return _underWay[target] ??= _make(song, target, rate).whenComplete(() {
      _underWay.remove(target);
    });
  }

  Future<String?> _make(Song song, String target, int rate) async {
    final file = File(target);
    if (file.existsSync()) {
      // Marks it as used, for _trim.
      await file.setLastModified(DateTime.now());
      return target;
    }
    final draft = '$target.part';
    final source = await _library.pathOf(song);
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
