// The arranger's screen at the sizes of a phone and a tablet: everything must
// fit, and its buttons must reach the arranger.
//
// With GF_PREVIEW_DIR set, each layout is also written there as a PNG.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:grooveforge_plugin_ui/grooveforge_plugin_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/l10n/app_localizations.dart';
import 'package:grooveforge/models/grooveforge_keyboard_plugin.dart';
import 'package:grooveforge/screens/arranger_screen.dart';
import 'package:grooveforge/services/arranger.dart';
import 'package:grooveforge/services/audio_engine.dart';
import 'package:grooveforge/services/audio_graph.dart';
import 'package:grooveforge/services/rack_state.dart';
import 'package:grooveforge/services/transport_engine.dart';

import '../support/fake_arranger.dart';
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
  late FakeArrangerPlayer player;
  late Arranger arranger;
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

  /// Shows the arranger over [count] parts on a screen of [size], runs [body].
  Future<void> withArranger(
    WidgetTester tester, {
    required Size size,
    required int count,
    Locale locale = const Locale('en'),
    required Future<void> Function() body,
  }) async {
    registerRhythms(['forro', 'xote', 'piseiro', 'worship', 'jazz_waltz']);
    player = FakeArrangerPlayer();
    arranger = Arranger(player, library: testLibrary());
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
          home: ArrangerScreen(arranger: arranger, band: FakeBand()),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    try {
      await body();
    } finally {
      arranger.stop();
      await tester.pumpWidget(const SizedBox.shrink());
      arranger.dispose();
      rack.dispose();
      await tester.pump(const Duration(seconds: 2));
    }
  }

  for (final (name, size) in [
    ('arranger_portrait', const Size(411, 890)),
    ('arranger_landscape', const Size(890, 411)),
    ('arranger_small', const Size(360, 640)),
    ('arranger_tablet', const Size(1280, 800)),
  ]) {
    testWidgets('everything fits: $name', (tester) async {
      await withArranger(tester,
          size: size,
          count: 5,
          locale: const Locale('pt'), body: () async {
        arranger
          ..takeKey(0x90, 45, 90)
          ..takeKey(0x90, 48, 90)
          ..takeKey(0x90, 52, 90);
        await tester.tap(find.text('TOCAR'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(player.played, hasLength(1));
        arranger.variation(1);
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Am'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await picture(tester, name);
      });
    });
  }

  testWidgets('a rhythm is chosen from the list', (tester) async {
    await withArranger(tester, size: const Size(890, 411), count: 2,
        body: () async {
      await tester.tap(find.text('Rhythms'));
      await tester.pumpAndSettle();
      await picture(tester, 'arranger_styles');
      await tester.tap(find.text('Xote'));
      await tester.pumpAndSettle();
      expect(arranger.style!.id, 'xote');
      expect(player.style!.id, 'xote');
    });
  });

  testWidgets('the levels of the band take the place of the display',
      (tester) async {
    await withArranger(tester, size: const Size(890, 411), count: 2,
        body: () async {
      await tester.tap(find.text('Levels'));
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsNWidgets(5));
      await picture(tester, 'arranger_levels');
    });
  });

  testWidgets('a sound of the right hand is switched on and off',
      (tester) async {
    await withArranger(tester, size: const Size(890, 411), count: 2,
        body: () async {
      final before = rack.mixer.parts.first.mix.layered;
      await tester.tap(find.byKey(const ValueKey('sound-switch-1')));
      await tester.pumpAndSettle();
      expect(rack.mixer.parts.first.mix.layered, !before);
    });
  });

  testWidgets('a touch on an instrument opens the bank', (tester) async {
    await withArranger(tester,
        size: const Size(890, 411),
        count: 2,
        locale: const Locale('pt'), body: () async {
      engine.sf2Presets[_sf] = {
        0: {0: 'Splendid Grand Piano', 48: 'Strings Swell', 89: 'Warm Pad'},
      };
      await tester.tap(find.byIcon(Icons.piano).first);
      await tester.pumpAndSettle();
      expect(find.text('Banco de instrumentos'), findsOneWidget);
      await picture(tester, 'arranger_bank');
      await tester.tap(find.text('Strings Swell').last);
      await tester.pumpAndSettle();
      expect(rack.mixer.parts.first.program, 48);
      expect(find.text('Banco de instrumentos'), findsNothing);
    });
  });

  testWidgets('a free place takes a new instrument', (tester) async {
    await withArranger(tester, size: const Size(411, 890), count: 1,
        body: () async {
      engine.sf2Presets[_sf] = {
        0: {0: 'Grand Piano', 48: 'Strings'},
      };
      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();
      await picture(tester, 'arranger_bank_portrait');
      await tester.tap(find.text('Strings'));
      await tester.pumpAndSettle();
      expect(rack.mixer.parts, hasLength(2));
      expect(rack.mixer.parts.last.program, 48);
    });
  });

  testWidgets('every drum of the rhythm has its fader', (tester) async {
    await withArranger(tester,
        size: const Size(890, 411),
        count: 2,
        locale: const Locale('pt'), body: () async {
      await tester.tap(find.text('Peças'));
      await tester.pumpAndSettle();
      expect(find.text('Triângulo'), findsOneWidget);
      await picture(tester, 'arranger_drums');
      final kick =
          arranger.pieces.firstWhere((piece) => piece.gmKey == 36);
      expect(arranger.levelOf(kick), 100);
      final fader = find.byWidgetPredicate(
          (w) => w is GFFader && w.value == 100 && w.label == '100%');
      await tester.drag(fader.first, const Offset(0, 40));
      await tester.pumpAndSettle();
      expect(arranger.pieces.any((p) => arranger.levelOf(p) < 100), isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
