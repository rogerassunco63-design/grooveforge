// The mixer screen at a phone's sizes, upright and on its side, and at a
// tablet's: six strips must fit without overflowing, and their controls must
// reach the parts.
//
// With GF_PREVIEW_DIR set, each layout is also written there as a PNG.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:grooveforge_plugin_ui/grooveforge_plugin_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/l10n/app_localizations.dart';
import 'package:grooveforge/models/grooveforge_keyboard_plugin.dart';
import 'package:grooveforge/models/keyboard_mix.dart';
import 'package:grooveforge/screens/mixer_screen.dart';
import 'package:grooveforge/services/audio_engine.dart';
import 'package:grooveforge/services/audio_graph.dart';
import 'package:grooveforge/services/mixer_controls.dart';
import 'package:grooveforge/services/mixer_scenes.dart';
import 'package:grooveforge/services/rack_state.dart';
import 'package:grooveforge/services/transport_engine.dart';
import 'package:grooveforge/widgets/mixer/mixer_strip.dart';

import '../support/recording_midi_sink.dart';

/// A soundfont path the engine believes is loaded.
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
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late AudioEngine engine;
  late RackState rack;
  final frame = GlobalKey();

  /// Writes what is on screen as [name], when pictures were asked for.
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

  /// Shows a mixer of [count] parts on a screen of [size], runs [body].
  Future<void> withMixer(
    WidgetTester tester, {
    required Size size,
    required int count,
    Locale locale = const Locale('en'),
    required Future<void> Function() body,
  }) async {
    engine = AudioEngine()..loadedSoundfonts.add(_sf);
    rack = RackState(engine, TransportEngine(), AudioGraph());
    engine.riffSink = RecordingMidiSink();
    const programs = [0, 4, 89, 48, 61, 33];
    for (var i = 0; i < count; i++) {
      rack.addPlugin(GrooveForgeKeyboardPlugin(
        id: 'part-$i',
        midiChannel: i + 1,
        soundfontPath: _sf,
        program: programs[i % programs.length],
      ));
    }
    for (final channel in engine.channels) {
      channel.soundfontPath = riffMode;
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
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const MixerScreen(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    try {
      await body();
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      rack.dispose();
      await tester.pump(const Duration(seconds: 2));
    }
  }

  KeyboardMix mixOf(int index) => rack.mixer.parts[index].mix;

  for (final (name, size) in [
    ('phone_portrait', const Size(411, 890)),
    ('phone_landscape', const Size(890, 411)),
    ('small_phone', const Size(360, 640)),
    ('tablet', const Size(1280, 800)),
  ]) {
    testWidgets('six strips fit: $name', (tester) async {
      await withMixer(tester, size: size, count: 6, body: () async {
        rack.mixer
          ..controllers = const ['microKEY', 'SMK37 Pro']
          ..assignController('part-0', 'microKEY')
          ..update(
            'part-1',
            (m) => m.copyWith(layered: true, volume: 80, transpose: 12),
          )
          ..update('part-2', (m) => m.copyWith(layered: true, volume: 60))
          ..update('part-4', (m) => m.copyWith(muted: true))
          ..update('part-5', (m) => m.copyWith(lowKey: 28, highKey: 59));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // The six parts and the master.
        expect(find.byType(GFFader), findsNWidgets(7));
        // All of them on screen, none hidden below.
        for (var i = 0; i < 7; i++) {
          final fader = tester.getRect(find.byType(GFFader).at(i));
          expect(fader.bottom, lessThanOrEqualTo(size.height));
        }
        await picture(tester, name);
      });
    });
  }

  for (final (name, size) in [
    ('pages_portrait', const Size(360, 640)),
    ('pages_landscape', const Size(870, 340)),
  ]) {
    testWidgets('a finger slides to the next six strips: $name',
        (tester) async {
      await withMixer(tester, size: size, count: 9, body: () async {
        expect(find.byType(MixerStrip), findsNWidgets(6));
        expect(find.text('1/2'), findsOneWidget);
        // From the name of a strip: a fader keeps the finger for itself.
        await tester.fling(
          find.textContaining('2 ·'),
          Offset(-size.width / 2, 0),
          1500,
        );
        await tester.pumpAndSettle();
        expect(find.text('2/2'), findsOneWidget);
        expect(find.byType(MixerStrip), findsNWidgets(3));
        expect(find.byIcon(Icons.add), findsOneWidget);
        expect(tester.takeException(), isNull);
        await picture(tester, name);
        await tester.tap(find.byIcon(Icons.chevron_left));
        await tester.pumpAndSettle();
        expect(find.byType(MixerStrip), findsNWidgets(6));
      });
    });
  }

  for (final (name, size) in [
    ('learn_portrait', const Size(360, 640)),
    ('learn_landscape', const Size(870, 340)),
  ]) {
    testWidgets('faders are linked by moving them: $name', (tester) async {
      await withMixer(
        tester,
        size: size,
        count: 7,
        locale: const Locale('pt'),
        body: () async {
          await tester.tap(find.byTooltip('Mapear faders e knobs'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Volume').first);
          await tester.pumpAndSettle();
          final controls = rack.mixer.controls;
          for (var i = 0; i < 6; i++) {
            controls.handle('SMK37 Pro', [0xB0, 21 + i, 64]);
          }
          await tester.pumpAndSettle();
          // The seventh strip is next, on the second page.
          expect(controls.selected, (kind: MixerControlKind.volume, part: 6));
          expect(find.text('2/2'), findsOneWidget);
          await tester.tap(find.byIcon(Icons.chevron_left));
          await tester.pumpAndSettle();
          expect(find.text('CC 21'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await picture(tester, name);

          await tester.tap(find.text('Concluir'));
          await tester.pumpAndSettle();
          controls.handle('SMK37 Pro', [0xB0, 21, 33]);
          await tester.pumpAndSettle();
          expect(mixOf(0).volume, 33);
          expect(find.byType(MixerStrip), findsNWidgets(6));
        },
      );
    });
  }

  for (final (name, size) in [
    ('split_portrait', const Size(360, 640)),
    ('split_landscape', const Size(870, 340)),
  ]) {
    testWidgets('a split is set by playing its keys: $name', (tester) async {
      await withMixer(
        tester,
        size: size,
        count: 4,
        locale: const Locale('pt'),
        body: () async {
          rack.mixer.update('part-1', (m) => m.copyWith(lowKey: 48));
          await tester.pumpAndSettle();
          await picture(tester, '${name}_strips');
          await tester.tap(find.textContaining('A0').first);
          await tester.pumpAndSettle();
          rack.mixer.onKeyPlayed!(36);
          rack.mixer.onKeyPlayed!(59);
          // Both ends are set: playing on changes nothing.
          rack.mixer.onKeyPlayed!(80);
          await tester.pumpAndSettle();
          expect((mixOf(0).lowKey, mixOf(0).highKey), (36, 59));
          expect(tester.takeException(), isNull);
          await picture(tester, name);
          // On its side, a phone has no height for one above the other.
          if (size.width > size.height) {
            expect(
              tester.getCenter(find.text('De')).dy,
              tester.getCenter(find.text('Até')).dy,
            );
          }
          await tester.tap(find.text('Todas as teclas'));
          await tester.pumpAndSettle();
          expect(mixOf(0).hasFullRange, isTrue);
          await tester.tap(find.text('Concluir'));
          await tester.pumpAndSettle();
          expect(rack.mixer.onKeyPlayed, isNull);
        },
      );
    });
  }

  testWidgets('a strip held by its name moves to another place',
      (tester) async {
    await withMixer(tester, size: const Size(870, 340), count: 4, body: () async {
      List<String> order() => [for (final p in rack.mixer.parts) p.id];
      final hold = await tester.startGesture(
        tester.getCenter(find.textContaining('1 ·')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await hold.moveTo(tester.getCenter(find.textContaining('3 ·').last));
      await tester.pump();
      await picture(tester, 'moving_landscape');
      await hold.up();
      await tester.pumpAndSettle();
      expect(order(), ['part-1', 'part-2', 'part-0', 'part-3']);
      expect(tester.takeException(), isNull);

      // One step back, from its settings.
      await tester.tap(find.textContaining('3 ·'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Move to the left'));
      await tester.tap(find.byTooltip('Move to the left'));
      await tester.pumpAndSettle();
      expect(order(), ['part-1', 'part-0', 'part-2', 'part-3']);
    });
  });

  testWidgets('a phone turns on its side, and back on the way out',
      (tester) async {
    final asked = <List<Object?>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemChrome.setPreferredOrientations') {
        asked.add(call.arguments as List<Object?>);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ));
    await withMixer(tester, size: const Size(411, 890), count: 1, body: () async {
      expect(asked.single, hasLength(2));
      // The button holds it upright instead.
      await tester.tap(find.byIcon(Icons.screen_rotation));
      await tester.pumpAndSettle();
      expect(asked.last, ['DeviceOrientation.portraitUp']);
    });
    expect(asked.last, isEmpty);
  });

  testWidgets('switches and fader reach the part', (tester) async {
    await withMixer(tester, size: const Size(411, 890), count: 2, body: () async {
      await tester.tap(find.byIcon(Icons.headphones).last);
      await tester.tap(find.byIcon(Icons.power_settings_new).first);
      await tester.drag(find.byType(GFFader).first, const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(mixOf(1).solo, isTrue);
      expect(mixOf(0).layered, isTrue);
      expect(mixOf(0).volume, lessThan(KeyboardMix.defaultVolume));
      expect(mixOf(1).volume, KeyboardMix.defaultVolume);
    });
  });

  testWidgets('the settings of a part fit in Portuguese', (tester) async {
    await withMixer(
      tester,
      size: const Size(890, 411),
      count: 1,
      locale: const Locale('pt'),
      body: () async {
        expect(find.text('Adicionar som'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.add));
        await tester.pumpAndSettle();
        await picture(tester, 'sound_list_pt');
        await tester.tap(find.byIcon(Icons.piano));
        await tester.pumpAndSettle();
        expect(find.text('Canal 2'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await picture(tester, 'part_settings_pt');
      },
    );
  });

  testWidgets('adding a sound opens its settings', (tester) async {
    await withMixer(tester, size: const Size(411, 890), count: 1, body: () async {
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.piano));
      await tester.pumpAndSettle();
      expect(rack.mixer.parts, hasLength(2));
      expect(find.text('Part 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await picture(tester, 'part_settings');

      await tester.tap(find.byTooltip('One semitone up'));
      await tester.pumpAndSettle();
      expect(mixOf(1).transpose, 1);

      await tester.ensureVisible(find.text('Remove this part'));
      await tester.tap(find.text('Remove this part'));
      await tester.pumpAndSettle();
      expect(rack.mixer.parts, hasLength(1));
    });
  });

  testWidgets('a part is given to one of two controllers', (tester) async {
    await withMixer(tester, size: const Size(890, 411), count: 2, body: () async {
      expect(find.byIcon(Icons.cable), findsNothing);
      rack.mixer.controllers = const ['microKEY', 'SMK37 Pro'];
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.cable).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('SMK37 Pro'));
      await tester.pumpAndSettle();
      expect(mixOf(0).controller, isNull);
      expect(mixOf(1).controller, 'SMK37 Pro');
    });
  });

  testWidgets('a phone on its side gives its height to the faders',
      (tester) async {
    await withMixer(tester, size: const Size(870, 340), count: 5, body: () async {
      rack.mixer
        ..controllers = const ['microKEY', 'SMK37 Pro']
        ..update('part-0', (m) => m.copyWith(layered: true));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final strip = tester.getSize(find.byType(MixerStrip).first);
      final fader = tester.getSize(find.byType(GFFader).first);
      expect(fader.height, greaterThan(strip.height * 0.7));
      // The switch touched on stage is at the bottom, easy to find.
      expect(
        tester.getCenter(find.byIcon(Icons.power_settings_new).first).dy,
        greaterThan(tester.getCenter(find.byIcon(Icons.cable).first).dy),
      );
      // Only the first part is on: the others are shown at rest.
      final parts = rack.mixer.parts;
      expect(parts.map(rack.mixer.isResting), [false, true, true, true, true]);
      await picture(tester, 'phone_landscape_short');
    });
  });

  testWidgets('the master fader sets the level of everything', (tester) async {
    await withMixer(tester, size: const Size(890, 411), count: 1, body: () async {
      final before = engine.fluidSynthGain.value;
      await tester.drag(find.byType(GFFader).last, const Offset(0, 40));
      expect(engine.fluidSynthGain.value, lessThan(before));
      expect(mixOf(0).volume, KeyboardMix.defaultVolume);
    });
  });

  for (final (name, size) in [
    ('scenes_landscape', const Size(890, 411)),
    ('scenes_portrait', const Size(411, 890)),
  ]) {
    testWidgets('a scene is saved, then called with one touch: $name',
        (tester) async {
      await withMixer(
        tester,
        size: size,
        count: 3,
        locale: const Locale('pt'),
        body: () async {
          await tester.tap(find.byIcon(Icons.grid_view));
          await tester.pumpAndSettle();

          // A free place takes the mixer as it is, under the name typed.
          await tester.tap(find.byIcon(Icons.add).first);
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), 'Piano + Pad');
          await tester.tap(find.text('SALVAR'));
          await tester.pumpAndSettle();
          expect(find.text('Piano + Pad'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await picture(tester, name);

          // The mixer changes, and one touch brings it back.
          rack
            ..removePlugin('part-2')
            ..setPluginPatch('part-0', 20);
          await tester.tap(find.text('Piano + Pad'));
          await tester.pumpAndSettle();
          expect(rack.mixer.parts.map((p) => p.program), [0, 4, 89]);

          await tester.longPress(find.text('Piano + Pad'));
          await tester.pumpAndSettle();
          await tester.tap(find.byIcon(Icons.delete_outline));
          await tester.pumpAndSettle();
          expect(MixerScenes.instance[0], isNull);
        },
      );
    });
  }
}
