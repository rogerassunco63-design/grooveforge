// The song player at a phone's sizes: that everything fits, that a touch plays,
// and that the song stays at hand in the mixer. Pictures as in
// mixer_screen_test.dart.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/l10n/app_localizations.dart';
import 'package:grooveforge/models/grooveforge_keyboard_plugin.dart';
import 'package:grooveforge/models/song_stem.dart';
import 'package:grooveforge/screens/chords_screen.dart';
import 'package:grooveforge/screens/mixer_screen.dart';
import 'package:grooveforge/screens/player_screen.dart';
import 'package:grooveforge/screens/song_screen.dart';
import 'package:grooveforge/screens/stems_screen.dart';
import 'package:grooveforge/services/audio_engine.dart';
import 'package:grooveforge/services/audio_graph.dart';
import 'package:grooveforge/services/mixer_controls.dart';
import 'package:grooveforge/services/rack_state.dart';
import 'package:grooveforge/services/song_analyser.dart';
import 'package:grooveforge/services/song_cache.dart';
import 'package:grooveforge/services/song_library.dart';
import 'package:grooveforge/services/song_player.dart';
import 'package:grooveforge/services/stem_separator.dart';
import 'package:grooveforge/services/transport_engine.dart';
import 'package:grooveforge/widgets/player/mini_player.dart';
import 'package:grooveforge/widgets/player/stem_sliders.dart';
import 'package:grooveforge/widgets/player/stem_strip.dart';

import '../support/fake_song_analysis.dart';
import '../support/fake_song_audio.dart';
import '../support/fake_stem_engine.dart';
import '../support/recording_midi_sink.dart';

const _sf = '/data/soundfonts/default_soundfont.sf2';

/// Where to write pictures of the layouts, or null not to.
final String? _previewDir = Platform.environment['GF_PREVIEW_DIR'];

/// Loads the real fonts for the pictures: tests draw text as blocks.
Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (_previewDir == null || root == null) return;
  final dir = '$root/bin/cache/artifacts/material_fonts';
  for (final (family, file) in [
    ('Roboto', 'Roboto-Regular.ttf'),
    ('MaterialIcons', 'MaterialIcons-Regular.otf'),
  ]) {
    final bytes = await File('$dir/$file').readAsBytes();
    await (FontLoader(family)..addFont(Future.value(bytes.buffer.asByteData())))
        .load();
  }
}

void main() {
  setUpAll(_loadFonts);

  late Directory temp;
  late FakeSongAudio audio;
  late SongPlayer player;
  late RackState rack;
  final frame = GlobalKey();

  Future<void> picture(WidgetTester tester, String name) async {
    if (_previewDir == null) return;
    await tester.runAsync(() async {
      final boundary =
          frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_previewDir/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  /// Shows [screen] in Portuguese on [size], with a library of six songs, a
  /// folder and a setlist, and runs [body].
  Future<void> withPlayer(
    WidgetTester tester, {
    required Size size,
    required Widget screen,
    required Future<void> Function(List<String> ids) body,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final ids = <String>[];
    await tester.runAsync(() async {
      temp = Directory.systemTemp.createTempSync('gf_player');
      final library = SongLibrary(root: Directory(p.join(temp.path, 'songs')));
      audio = FakeSongAudio();
      player = SongPlayer(
        library: library,
        audio: audio,
        cache: SongCache(library, audio,
            folder: Directory(p.join(temp.path, 'cache'))),
      );
      SongPlayer.instance = player;
      StemSeparator.instance = StemSeparator(
        player: player,
        audio: audio,
        engine: FakeStemEngine(),
      );
      SongAnalyser.instance = SongAnalyser(
        library: library,
        audio: audio,
        engine: FakeSongAnalysisEngine(),
        fetch: (model) async => model.fileName,
        // As before the chords were first asked for.
        isPresent: (_) async => false,
      );
      final songs = await library.add([
        for (final name in ['Abertura', 'Balada', 'Forró', 'Solo', 'Valsa'])
          (File(p.join(temp.path, '$name.mp3'))..writeAsStringSync(name)).path,
      ]);
      ids.addAll([for (final song in songs) song.id]);
      library
        ..addFolder('Ensaio')
        ..update(songs[1].copyWith(isFavourite: true));
      final show = library.addSetlist('Domingo');
      library.updateSetlist(
        show.id,
        (list) => list.copyWith(songs: [ids[2], ids[0]]),
      );
    });

    final engine = AudioEngine()..loadedSoundfonts.add(_sf);
    rack = RackState(engine, TransportEngine(), AudioGraph());
    engine.riffSink = RecordingMidiSink();
    for (var i = 0; i < 6; i++) {
      rack.addPlugin(GrooveForgeKeyboardPlugin(
        id: 'part-$i',
        midiChannel: i + 1,
        soundfontPath: _sf,
        program: i * 8,
      ));
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<RackState>.value(value: rack),
        ChangeNotifierProvider<AudioEngine>.value(value: engine),
      ],
      child: RepaintBoundary(
        key: frame,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(useMaterial3: true),
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: screen,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    try {
      await body(ids);
    } finally {
      player.close();
      await tester.pumpWidget(const SizedBox.shrink());
      rack.dispose();
      await tester.pump(const Duration(seconds: 2));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        temp.deleteSync(recursive: true);
      });
    }
  }

  for (final (name, screen, size) in [
    ('song_landscape', const SongScreen(), const Size(870, 340)),
    ('song_portrait', const SongScreen(), const Size(360, 700)),
    ('player_tablet', const PlayerScreen(), const Size(1280, 800)),
  ]) {
    testWidgets('the player fits: $name', (tester) async {
      await withPlayer(
        tester,
        size: size,
        screen: screen,
        body: (ids) async {
          expect(find.text('Escolha uma música para tocar.'), findsOneWidget);
          await tester.runAsync(() => player.playSong(ids[0], queue: ids));
          player
            ..seek(const Duration(seconds: 40))
            ..setLoopStart()
            ..seek(const Duration(seconds: 75))
            ..setLoopEnd()
            ..setStretch(speed: 0.85, semitones: 2);
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.text('Abertura'), findsWidgets);
          expect(find.text('85%'), findsOneWidget);
          expect(find.text('+2'), findsOneWidget);
          await picture(tester, name);

          await tester.tap(find.byTooltip('Pausar'));
          await tester.pump();
          expect(audio.isPlaying, isFalse);
          await tester.tap(find.byTooltip('Avançar 10 s'));
          expect(player.position.value, const Duration(seconds: 85));
        },
      );
    });
  }

  for (final (name, size) in [
    ('player_landscape', const Size(870, 340)),
    ('player_portrait', const Size(360, 700)),
  ]) {
    testWidgets('a song chosen opens on a page of its own: $name',
        (tester) async {
      await withPlayer(
        tester,
        size: size,
        screen: const PlayerScreen(),
        body: (ids) async {
          expect(find.byType(MiniPlayer), findsNothing);
          await tester.runAsync(() async {
            await tester.tap(find.text('Balada'));
            await Future<void>.delayed(const Duration(milliseconds: 200));
          });
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(SongScreen), findsOneWidget);
          expect(player.isPlaying, isTrue);

          // Back in the library, it stays at hand.
          await tester.tap(find.byType(BackButton));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(SongScreen), findsNothing);
          // The band of the song that plays ends where the list does.
          await tester.drag(find.text('Forró'), const Offset(0, -45));
          await tester.pump();
          expect(tester.takeException(), isNull);
          await picture(tester, name);
          await tester.tap(find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.text('Balada'),
          ));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(SongScreen), findsOneWidget);
        },
      );
    });
  }

  testWidgets('shelves and search choose what is shown', (tester) async {
    await withPlayer(
      tester,
      size: const Size(870, 340),
      screen: const PlayerScreen(),
      body: (_) async {
        await tester.tap(find.text('Domingo'));
        await tester.pumpAndSettle();
        expect(find.byType(ReorderableListView), findsOneWidget);
        expect(find.text('Balada'), findsNothing);
        await tester.ensureVisible(find.text('Ensaio'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ensaio'));
        await tester.pumpAndSettle();
        expect(find.text('Nenhuma música aqui ainda.'), findsOneWidget);
        await tester.ensureVisible(find.text('Todas'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Todas'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'val');
        await tester.pumpAndSettle();
        expect(find.text('Valsa'), findsOneWidget);
        expect(find.text('Balada'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets("the player's buttons are linked to a controller",
      (tester) async {
    await withPlayer(
      tester,
      size: const Size(870, 340),
      screen: const PlayerScreen(),
      body: (ids) async {
        await tester.runAsync(() => player.playSong(ids[0], queue: ids));
        await tester.pump();
        await tester.tap(find.byTooltip('Mapear faders e knobs'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Tocar'));
        await tester.pump();
        final controls = rack.mixer.controls
          ..handle('SMK', [0xB0, 50, 127])
          ..handle('SMK', [0xB0, 50, 0])
          ..select((kind: MixerControlKind.songVolume, part: 0))
          ..handle('SMK', [0xB0, 51, 1]);
        await tester.pump();
        expect(find.text('CC 50'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await picture(tester, 'player_learn');
        await tester.tap(find.text('Concluir'));
        await tester.pump();

        controls
          ..handle('SMK', [0xB0, 50, 127])
          ..handle('SMK', [0xB0, 51, 90]);
        expect(player.isPlaying, isFalse);
        expect(player.volume, 90);
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  for (final (name, size) in [
    ('stems_landscape', const Size(870, 340)),
    ('stems_portrait', const Size(360, 700)),
    ('stems_tablet', const Size(1280, 800)),
  ]) {
    testWidgets('the instruments of a song are mixed: $name', (tester) async {
      await withPlayer(
        tester,
        size: size,
        screen: const SongScreen(),
        body: (ids) async {
          await tester.runAsync(() async {
            await player.playSong(ids[0], queue: ids);
            await StemSeparator.instance.separate(ids[0]);
          });
          await tester.pump();
          await tester.tap(find.text('Pistas'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(StemStrip), findsNWidgets(6));
          await tester.tap(find.text('Sem voz'));
          player.updateStem(
            SongStem.guitar,
            (mix) => mix.copyWith(volume: 70, pan: 90),
          );
          await tester.pump(const Duration(milliseconds: 200));
          expect(player.song!.stems![SongStem.vocals]!.muted, isTrue);
          expect(tester.takeException(), isNull);
          await picture(tester, name);

          await tester.tap(find.text('Restaurar'));
          await tester.pump();
          expect(player.isStemAudible(SongStem.vocals), isTrue);

          await tester.tap(find.byTooltip('Mapear faders e knobs'));
          await tester.pump();
          await tester.tap(find.text('Volume').first);
          rack.mixer.controls
            ..handle('SMK', [0xB0, 60, 1])
            ..handle('SMK', [0xB0, 61, 1])
            ..setLearning(false)
            ..handle('SMK', [0xB0, 61, 33]);
          await tester.pump();
          expect(player.song!.stems![SongStem.drums]!.volume, 33);
          expect(tester.takeException(), isNull);
        },
      );
    });
  }

  for (final (name, size) in [
    ('chords_landscape', const Size(870, 340)),
    ('chords_portrait', const Size(360, 700)),
    ('chords_tablet', const Size(1280, 800)),
  ]) {
    testWidgets('the chords of a song pass by: $name', (tester) async {
      await withPlayer(
        tester,
        size: size,
        screen: const SongScreen(),
        body: (ids) async {
          await tester.runAsync(() => player.playSong(ids[0], queue: ids));
          await tester.pump();
          await tester.tap(find.text('Acordes'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(tester.takeException(), isNull);
          await tester.runAsync(() => SongAnalyser.instance.analyse(ids[0]));
          // Bars of 2.4 s: C, G, Am, F. In the third, near its end.
          player.seek(const Duration(milliseconds: 6700));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          final large = find.byType(ChordsScreen);
          Finder chord(String name) =>
              find.descendant(of: large, matching: find.text(name));
          expect(chord('Am'), findsWidgets);
          expect(find.textContaining('Tom C'), findsOneWidget);
          expect(find.textContaining('100 BPM'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await picture(tester, name);

          // In the key it is played in.
          player.setStretch(semitones: 2, speed: 0.5);
          await tester.pump();
          expect(chord('Bm'), findsWidgets);
          expect(chord('D  +2'), findsOneWidget);
          expect(find.textContaining('Tom D'), findsOneWidget);
          expect(find.textContaining('50 BPM'), findsOneWidget);

          // A touch on the next chord goes there: the large one, then the
          // one after it, in the row.
          await tester.tap(chord('G').first);
          await tester.pump();
          expect(player.position.value.inMilliseconds, closeTo(7200, 40));
          await tester.pump(const Duration(milliseconds: 20));
          await tester.tap(chord('D').at(1));
          await tester.pump();
          expect(player.position.value.inMilliseconds, closeTo(9600, 40));

          // With the bass, or without.
          player.setStretch(semitones: 0);
          await tester.pump();
          expect(chord('G/B'), findsWidgets);
          await tester.tap(find.text('Avançado'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.tap(find.text('Básico').last);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(chord('G/B'), findsNothing);
          expect(chord('G'), findsWidgets);
        },
      );
    });
  }

  for (final (name, screen, size) in [
    ('song_chords_portrait', const SongScreen(), const Size(411, 850)),
    ('song_chords_landscape', const SongScreen(), const Size(870, 340)),
    ('stems_chords_portrait', const StemsScreen(), const Size(360, 700)),
    ('stems_chords_landscape', const StemsScreen(), const Size(870, 340)),
    ('mixer_chords', const MixerScreen(), const Size(870, 340)),
  ]) {
    testWidgets('the chords are at hand elsewhere: $name', (tester) async {
      await withPlayer(
        tester,
        size: size,
        screen: screen,
        body: (ids) async {
          await tester.runAsync(() async {
            await player.playSong(ids[0], queue: ids);
            await StemSeparator.instance.separate(ids[0]);
            await SongAnalyser.instance.analyse(ids[0]);
          });
          player.seek(const Duration(milliseconds: 3000));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          expect(find.textContaining('G'), findsWidgets);
          expect(tester.takeException(), isNull);
          await picture(tester, name);
        },
      );
    });
  }

  testWidgets('a song is split after asking', (tester) async {
    await withPlayer(
      tester,
      size: const Size(360, 700),
      screen: const SongScreen(),
      body: (ids) async {
        await tester.runAsync(() => player.playSong(ids[0], queue: ids));
        await tester.pump();
        await tester.tap(find.text('Separar'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.text('Esquentar menos'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        await picture(tester, 'split_song');
        await tester.tap(find.widgetWithText(FilledButton, 'Separar'));
        // Each file written needs real time, then a turn of the test's own.
        bool isDone() =>
            player.song!.stems != null && !StemSeparator.instance.isBusy;
        for (var i = 0; i < 100 && !isDone(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 500));
        expect(await StemSeparator.instance.isGentle(), isTrue);
        expect(find.byType(StemSliders), findsOneWidget);
        await tester.tap(find.text('Voz'));
        await tester.pump();
        expect(player.isStemAudible(SongStem.vocals), isFalse);
      },
    );
  });

  testWidgets('a song without tracks shows no strip to an empty screen',
      (tester) async {
    await withPlayer(
      tester,
      size: const Size(870, 340),
      screen: const StemsScreen(),
      body: (_) async => expect(tester.takeException(), isNull),
    );
  });

  for (final (name, size) in [
    ('mixer_with_song_landscape', const Size(870, 340)),
    ('mixer_with_song_portrait', const Size(411, 890)),
    ('mixer_with_song_small', const Size(360, 640)),
  ]) {
    testWidgets('the song stays at hand in the mixer: $name', (tester) async {
      await withPlayer(
        tester,
        size: size,
        screen: const MixerScreen(),
        body: (ids) async {
          await tester.runAsync(() => player.playSong(ids[2], queue: ids));
          player.seek(const Duration(seconds: 70));
          await tester.pump();
          expect(find.text('Forró'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await picture(tester, name);
          await tester.tap(find.byTooltip('Pausar'));
          await tester.pump();
          expect(player.isPlaying, isFalse);
          expect(find.byType(MiniPlayer), findsOneWidget);

          await tester.tap(find.byIcon(Icons.music_note));
          await tester.pumpAndSettle();
          expect(find.byType(PlayerScreen), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    });
  }
}
