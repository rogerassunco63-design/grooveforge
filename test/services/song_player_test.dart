// Tests for the song library and its player: that nothing is lost between two
// sessions, and that the right song plays, from the right place.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/services/song_cache.dart';
import 'package:grooveforge/services/song_library.dart';
import 'package:grooveforge/services/song_player.dart';

import '../support/fake_song_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late SongLibrary library;
  late FakeSongAudio audio;
  late SongPlayer player;

  /// Files as chosen on the device, called [names].
  List<String> files(List<String> names) => [
        for (final name in names)
          (File(p.join(temp.path, 'chosen', name))
                ..createSync(recursive: true)
                ..writeAsStringSync(name))
              .path,
      ];

  SongLibrary openLibrary() =>
      SongLibrary(root: Directory(p.join(temp.path, 'songs')));

  List<String> titles(SongShelf shelf, {String query = ''}) =>
      [for (final s in library.songsOn(shelf, query: query)) s.title];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('gf_songs');
    library = openLibrary();
    audio = FakeSongAudio();
    player = SongPlayer(
      library: library,
      audio: audio,
      cache: SongCache(library, audio,
          folder: Directory(p.join(temp.path, 'cache'))),
    );
  });

  tearDown(() async {
    player
      ..close()
      ..dispose();
    // The save a change asked for, before its folder goes.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    temp.deleteSync(recursive: true);
  });

  group('library', () {
    test('songs, folders and setlists come back', () async {
      final songs = await library.add(files(['Beta.mp3', 'alfa.M4A']));
      library
        ..addFolder('Louvor')
        ..update(songs[0].copyWith(
          folder: 'Louvor',
          isFavourite: true,
          speed: 0.8,
          semitones: -2,
        ))
        ..update(songs[1].withLoop(
          const Duration(seconds: 3),
          const Duration(seconds: 9),
        ));
      final show = library.addSetlist('Domingo');
      library.updateSetlist(
        show.id,
        (list) => list.copyWith(songs: [songs[0].id, songs[1].id]),
      );
      await library.save();

      library = openLibrary();
      await library.load();
      expect(titles(SongLibrary.all), ['alfa', 'Beta']);
      expect(titles((kind: SongShelfKind.folder, id: 'Louvor')), ['Beta']);
      expect(titles((kind: SongShelfKind.favourites, id: '')), ['Beta']);
      expect(
        titles((kind: SongShelfKind.setlist, id: show.id)),
        ['Beta', 'alfa'],
      );
      final beta = library[songs[0].id]!;
      expect((beta.speed, beta.semitones), (0.8, -2));
      expect(library[songs[1].id]!.isLooping, isTrue);
      expect(File(await library.pathOf(beta)).readAsStringSync(), 'Beta.mp3');
    });

    test('a search looks at the shelf shown, without regard to capitals',
        () async {
      await library.add(files(['Casa.mp3', 'Rua.mp3']));
      expect(titles(SongLibrary.all, query: ' cAS'), ['Casa']);
      expect(
        titles((kind: SongShelfKind.favourites, id: ''), query: 'casa'),
        isEmpty,
      );
    });

    test('a folder removed leaves its songs, a song removed leaves nothing',
        () async {
      library.addFolder('Forró');
      final song = (await library.add(files(['x.mp3']), folder: 'Forró')).single;
      final show = library.addSetlist('Show');
      library
        ..updateSetlist(show.id, (list) => list.copyWith(songs: [song.id]))
        ..removeFolder('Forró');
      expect(library.folders, isEmpty);
      expect(library[song.id]!.folder, '');

      final path = await library.pathOf(song);
      await player.removeSong(song.id);
      expect(titles(SongLibrary.all), isEmpty);
      expect(library.setlists.single.songs, isEmpty);
      expect(File(path).existsSync(), isFalse);
    });
  });

  group('player', () {
    test('a song plays with what was set for it', () async {
      final song = (await library.add(files(['a.mp3']))).single;
      library.update(song
          .copyWith(speed: 0.75, semitones: 3)
          .withLoop(const Duration(seconds: 1), const Duration(seconds: 2)));
      expect(await player.playSong(song.id), isTrue);
      expect(player.isPlaying && audio.isPlaying, isTrue);
      expect(
        audio.calls,
        ['open 1', 'volume 1.00', 'stretch 0.75 3', 'loop 48000 96000'],
      );
      expect(player.song!.length, const Duration(seconds: 200));
    });

    test('a file that cannot be read says so, and plays nothing', () async {
      final song = (await library.add(files(['bad.mp3']))).single;
      audio.unreadable = song.fileName;
      expect(await player.playSong(song.id), isFalse);
      expect(player.song, isNull);
      expect(player.isPlaying, isFalse);
    });

    test('ten seconds either way stay within the song', () async {
      final song = (await library.add(files(['a.mp3']))).single;
      await player.playSong(song.id);
      player.seekBy(-SongPlayer.skip);
      expect(player.position.value, Duration.zero);
      player
        ..seek(const Duration(seconds: 195))
        ..seekBy(SongPlayer.skip);
      expect(player.position.value, const Duration(seconds: 200));
    });

    test('next and previous follow the list, and the next is ready', () async {
      final songs = await library.add(files(['a.mp3', 'b.mp3', 'c.mp3']));
      final queue = [for (final song in songs) song.id];
      await player.playSong(queue[0], queue: queue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audio.decoded, hasLength(2));
      await player.next();
      expect(player.song!.title, 'b');
      player.seek(const Duration(seconds: 30));
      await player.previous();
      expect(player.song!.title, 'b');
      expect(player.position.value, Duration.zero);
      await player.previous();
      expect(player.song!.title, 'a');
    });

    test('at the end it stops, repeats, or goes on', () async {
      final songs = await library.add(files(['a.mp3', 'b.mp3']));
      final queue = [for (final song in songs) song.id];
      Future<void> finish() async {
        audio.hasEnded = true;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }

      await player.playSong(queue[0], queue: queue);
      await finish();
      expect(player.isPlaying, isFalse);
      expect(player.position.value, Duration.zero);

      await player.setEnd(SongEnd.repeat);
      player.toggle();
      await finish();
      expect((player.isPlaying, player.song!.title), (true, 'a'));

      await player.setEnd(SongEnd.next);
      await finish();
      expect((player.isPlaying, player.song!.title), (true, 'b'));
      // Nothing after the last one.
      await finish();
      expect((player.isPlaying, player.song!.title), (false, 'b'));
    });

    test('a loop is closed where the song is, with one button', () async {
      final song = (await library.add(files(['a.mp3']))).single;
      await player.playSong(song.id);
      player
        ..seek(const Duration(seconds: 10))
        ..stepLoop()
        ..seek(const Duration(seconds: 14))
        ..stepLoop();
      expect(audio.calls.last, 'loop 480000 672000');
      player.stepLoop();
      expect(audio.calls.last, 'loop 0 0');
      expect(player.song!.isLooping, isFalse);
    });

    test('the level is kept for the next session', () async {
      await player.setVolume(64);
      final later = SongPlayer(library: library, audio: audio);
      await later.load();
      expect(later.volume, 64);
      later.dispose();
    });
  });
}
