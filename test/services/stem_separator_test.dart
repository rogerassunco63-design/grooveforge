// Tests for splitting a song: that its instruments arrive whole or not at all,
// and that the player mixes them as the strips say.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/models/song.dart';
import 'package:grooveforge/models/song_stem.dart';
import 'package:grooveforge/services/song_cache.dart';
import 'package:grooveforge/services/song_library.dart';
import 'package:grooveforge/services/song_player.dart';
import 'package:grooveforge/services/stem_separator.dart';

import '../support/fake_song_audio.dart';
import '../support/fake_stem_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late SongLibrary library;
  late FakeSongAudio audio;
  late SongPlayer player;
  late FakeStemEngine engine;
  late StemSeparator separator;
  late Song song;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('gf_stems');
    library = SongLibrary(root: Directory(p.join(temp.path, 'songs')));
    audio = FakeSongAudio();
    player = SongPlayer(
      library: library,
      audio: audio,
      cache: SongCache(library, audio,
          folder: Directory(p.join(temp.path, 'cache'))),
    );
    engine = FakeStemEngine();
    separator = StemSeparator(
      player: player,
      audio: audio,
      engine: engine,
    );
    final file = File(p.join(temp.path, 'a.mp3'))..writeAsStringSync('a');
    song = (await library.add([file.path])).single;
  });

  tearDown(() async {
    player
      ..close()
      ..dispose();
    await library.save();
    temp.deleteSync(recursive: true);
  });

  Future<List<String>> stemsOnDisk() async {
    final folder = Directory(p.join(temp.path, 'songs', 'stems'));
    if (!folder.existsSync()) return const [];
    return [
      for (final entity in folder.listSync(recursive: true))
        if (entity is File) p.basename(entity.path),
    ]..sort();
  }

  test('a song played meanwhile goes on with its instruments', () async {
    await player.playSong(song.id);
    player.seek(const Duration(seconds: 50));
    audio.calls.clear();
    expect(await separator.separate(song.id), StemResult.done);
    expect(audio.calls, containsAllInOrder(['open 6', 'seek 2400000']));
    expect(player.isPlaying, isTrue);
    expect(await stemsOnDisk(),
        [for (final stem in SongStem.values) '${stem.name}.gfo']..sort());
    // The network's order is not the one on screen.
    expect(p.basename(engine.outputs.first), 'drums-raw.wav');
    expect(separator.isBusy, isFalse);
  });

  test('one stopped halfway leaves the song as it was', () async {
    engine.onSeparate = separator.cancel;
    expect(await separator.separate(song.id), StemResult.cancelled);
    expect(engine.isCancelled, isTrue);
    expect(library[song.id]!.stems, isNull);
    expect(await stemsOnDisk(), isEmpty);
  });

  test('a failure is told, and leaves nothing behind', () async {
    engine.error = PlatformException(code: 'FAILED');
    expect(await separator.separate(song.id), StemResult.failed);
    expect(await stemsOnDisk(), isEmpty);
    // And it can be tried again.
    engine.error = null;
    expect(await separator.separate(song.id), StemResult.done);
  });

  test('the time left is told once the pace is known', () async {
    final told = <Duration?>[];
    separator.addListener(() => told.add(separator.timeLeft));
    engine.onSeparate = () => expect(separator.timeLeft, isNotNull);
    await separator.separate(song.id);
    // Not before the network runs, nor after.
    expect(told.first, isNull);
    expect(told.last, isNull);
  });

  test('levels, mute, solo and pan reach the tracks', () async {
    await separator.separate(song.id);
    await player.playSong(song.id);
    expect(audio.tracks[0], (1.0, 1.0));
    player
      ..updateStem(SongStem.vocals, (mix) => mix.copyWith(muted: true))
      ..updateStem(SongStem.bass, (mix) => mix.copyWith(volume: 50))
      ..updateStem(SongStem.piano, (mix) => mix.copyWith(pan: 0));
    expect(audio.tracks[SongStem.vocals.index], (0.0, 0.0));
    expect(audio.tracks[SongStem.bass.index], (0.25, 0.25));
    expect(audio.tracks[SongStem.piano.index], (1.0, 0.0));
    player.updateStem(SongStem.drums, (mix) => mix.copyWith(solo: true));
    expect(audio.tracks[SongStem.drums.index], (1.0, 1.0));
    expect(audio.tracks[SongStem.guitar.index], (0.0, 0.0));
    player.resetStems();
    expect(audio.tracks.values.toSet(), {(1.0, 1.0)});
  });

  test('the mix of the instruments is kept with the song', () async {
    await separator.separate(song.id);
    await player.playSong(song.id);
    player.updateStem(SongStem.vocals, (mix) => mix.copyWith(muted: true));
    final read = Song.fromJson(library[song.id]!.toJson());
    expect(read.stems![SongStem.vocals]!.muted, isTrue);
    expect(read.stems, hasLength(6));
  });

  test('without its tracks, the song is whole again', () async {
    await player.playSong(song.id);
    await separator.separate(song.id);
    audio.calls.clear();
    await separator.discard(song.id);
    expect(audio.calls, contains('open 1'));
    expect(await stemsOnDisk(), isEmpty);
    expect(library[song.id]!.stems, isNull);
  });

  test('songs wait for their turn', () async {
    final files = [
      for (final name in ['b', 'c', 'd'])
        (File(p.join(temp.path, '$name.mp3'))..writeAsStringSync(name)).path,
    ];
    final others = await library.add(files);
    final ids = [song.id, for (final other in others) other.id];
    await separator.setGentle(true);
    separator
      ..enqueue(ids)
      ..dequeue(ids[2]);
    expect(separator.songId, ids[0]);
    expect(separator.isWaiting(ids[1]), isTrue);
    while (separator.isBusy) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(
      [for (final id in ids) library[id]!.stems != null],
      [true, true, false, true],
    );
    expect(engine.isGentle, isTrue);
  });

  test('songs split long ago come to take less room', () async {
    await separator.separate(song.id);
    final folder = await library.stemFolder(song.id);
    for (final stem in SongStem.values) {
      File(p.join(folder.path, '${stem.name}.gfo'))
          .renameSync(p.join(folder.path, '${stem.name}.wav'));
    }
    expect(p.extension((await library.stemPaths(song)).first), '.wav');
    await separator.packOldSongs();
    expect(await stemsOnDisk(),
        [for (final stem in SongStem.values) '${stem.name}.gfo']..sort());
    expect(p.extension((await library.stemPaths(song)).first), '.gfo');
  });

  test('only one song at a time', () async {
    final first = separator.separate(song.id);
    expect(separator.isBusy, isTrue);
    expect(await separator.separate(song.id), StemResult.cancelled);
    expect(await first, StemResult.done);
  });
}
