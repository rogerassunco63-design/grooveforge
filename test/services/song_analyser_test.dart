// Tests for finding the chords of songs: that they are kept, that a failure
// says why, and that nothing is left behind.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/models/keyboard_mix.dart';
import 'package:grooveforge/models/song.dart';
import 'package:grooveforge/models/song_analysis.dart';
import 'package:grooveforge/models/song_stem.dart';
import 'package:grooveforge/services/song_analyser.dart';
import 'package:grooveforge/services/song_library.dart';

import '../support/fake_song_analysis.dart';
import '../support/fake_song_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late SongLibrary library;
  late FakeSongAudio audio;
  late FakeSongAnalysisEngine engine;
  late Song song;
  IOException? downloadError;

  SongAnalyser create() => SongAnalyser(
        library: library,
        audio: audio,
        engine: engine,
        fetch: (model) async {
          if (downloadError case final error?) throw error;
          return model.fileName;
        },
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    downloadError = null;
    temp = Directory.systemTemp.createTempSync('gf_analysis');
    library = SongLibrary(root: Directory(p.join(temp.path, 'songs')));
    audio = FakeSongAudio();
    engine = FakeSongAnalysisEngine();
    final file = File(p.join(temp.path, 'a.mp3'))..writeAsStringSync('a');
    song = (await library.add([file.path])).single;
  });

  tearDown(() async {
    await library.save();
    temp.deleteSync(recursive: true);
  });

  List<String> filesLeft() => [
        for (final file
            in Directory(p.join(temp.path, 'songs', 'analysis')).listSync())
          p.basename(file.path),
      ];

  test('a song is listened to once', () async {
    final analyser = create();
    final states = <AnalysisState>{};
    analyser.addListener(() => states.add(analyser.stateOf(song.id)));
    expect(analyser.of(song), isNull);
    await analyser.analyse(song.id);
    expect(states, {
      AnalysisState.downloading,
      AnalysisState.listening,
      AnalysisState.idle,
    });
    expect(analyser.of(song)!.key.name, 'C');
    expect(filesLeft(), ['${song.id}.json']);

    // Another day.
    final later = create();
    await later.load(song.id);
    expect(later.of(song)!.beats, hasLength(analyser.of(song)!.beats.length));
    expect(engine.count, 1);
  });

  test('a song that opens is listened to only with the networks there',
      () async {
    var isPresent = false;
    final analyser = SongAnalyser(
      library: library,
      audio: audio,
      engine: engine,
      fetch: (model) async => model.fileName,
      isPresent: (_) async => isPresent,
    );
    await analyser.prepare(song.id);
    expect(engine.count, 0);
    isPresent = true;
    await analyser.prepare(song.id);
    await analyser.prepare(song.id);
    expect(engine.count, 1);
  });

  test('a song that was split is heard with its bass alone', () async {
    final analyser = create();
    await analyser.analyse(song.id);
    expect(engine.hadBass, isFalse);
    library.update(song.copyWith(
      stems: {for (final stem in SongStem.values) stem: const KeyboardMix()},
    ));
    await analyser.analyse(song.id);
    expect(engine.hadBass, isTrue);
    expect(filesLeft(), ['${song.id}.json']);
  });

  test('the level chosen is kept', () async {
    expect(create().level, ChordLevel.advanced);
    await create().setLevel(ChordLevel.basic);
    final later = create();
    await later.loadSettings();
    expect(later.level, ChordLevel.basic);
  });

  test('a failure says why, and can be tried again', () async {
    final analyser = create();
    downloadError = const SocketException('offline');
    await analyser.analyse(song.id);
    expect(analyser.stateOf(song.id), AnalysisState.noNetwork);

    downloadError = null;
    engine.error = PlatformException(code: 'FAILED');
    await analyser.analyse(song.id);
    expect(analyser.stateOf(song.id), AnalysisState.failed);
    expect(filesLeft(), isEmpty);

    engine.error = null;
    audio.unreadable = '.mp3';
    await analyser.analyse(song.id);
    expect(analyser.stateOf(song.id), AnalysisState.failed);
    expect(analyser.isBusy, isFalse);

    audio.unreadable = null;
    await analyser.analyse(song.id);
    expect(analyser.of(song), isNotNull);
  });

  test('a song that goes takes its chords along', () async {
    await create().analyse(song.id);
    await library.remove(song.id);
    expect(filesLeft(), isEmpty);
  });

  test('a damaged file is as none', () async {
    final file = await library.analysisFile(song.id);
    await file.writeAsString('{"version":');
    final analyser = create();
    await analyser.load(song.id);
    expect(analyser.of(song), isNull);
  });
}
