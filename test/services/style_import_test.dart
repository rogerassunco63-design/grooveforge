// Files of rhythms, brought in from the formats players have. The files are
// made here, laid out as real ones are: nobody's own may be kept in the
// repository.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/models/arranger_style.dart';
import 'package:grooveforge/services/arranger.dart';
import 'package:grooveforge/services/arranger_library.dart';
import 'package:grooveforge/services/sf2_parser.dart';
import 'package:grooveforge/services/style_import/imported_styles.dart';

import '../support/fake_arranger.dart';

/// Little-endian bytes, put one after the other or at a place.
class _Bytes {
  final List<int> all = [];

  void add(List<int> bytes) => all.addAll(bytes);
  void zeros(int count) => all.addAll(List.filled(count, 0));
  void long(int value) =>
      add([for (var i = 0; i < 4; i++) value >> (8 * i) & 255]);

  /// A title: its length, the name, the version.
  void title(String name, [String after = '']) {
    final text = utf8.encode('$name\r1.2.9\r$after');
    long(text.length);
    add(text);
  }
}

/// A table of [size] bytes with 32-bit values at the places given.
List<int> _table(int size, Map<int, int> longs, [Map<int, int> bytes = const {}]) {
  final data = ByteData(size);
  longs.forEach((at, value) => data.setInt32(at, value, Endian.little));
  bytes.forEach(data.setUint8);
  return data.buffer.asUint8List();
}

/// A tone of [frames] frames.
List<int> _tone(int frames, double hertz, {int channels = 1}) {
  final data = ByteData(frames * 2 * channels);
  for (var i = 0; i < frames; i++) {
    final value =
        (12000 * math.sin(2 * math.pi * hertz * i / 44100)).round();
    for (var c = 0; c < channels; c++) {
      data.setInt16((i * channels + c) * 2, value, Endian.little);
    }
  }
  return data.buffer.asUint8List();
}

/// A zone of an instrument.
List<int> _zone(
  int key,
  int frames, {
  int number = 0,
  int channels = 1,
  String name = '-',
}) =>
    _table(97, {
      37: 44100, 41: number, 45: frames, 53: 100, 57: 0, //
      69: number == 0 ? 0 : 2, 73: 100, 77: frames - 10,
    }, {
      for (final (i, byte) in utf8.encode(name).indexed) 2 + i: byte,
      0: key, 1: 32, 33: 0x44, 34: 0xAC, 35: 16, 36: channels, //
    });

/// A small `.Set`: a kit with sounds of its own, a bass on a shared one, and
/// one rhythm of two sections.
Uint8List _set() {
  const shared = 2000, drum = 800;
  final out = _Bytes()
    ..add(ascii.encode('Music Studio Music'))
    ..zeros(0xc5 - 18)
    ..long(1)
    // The first shared recording: 0 here, 1 where it is used.
    ..long(0)
    ..long(shared * 2)
    ..add(_tone(shared, 65.4))
    ..zeros(100)
    ..title('Kit Zabumba')
    ..add(_table(133, {}, {132: 2}))
    ..add(_zone(36, drum, name: 'Bumbo'))
    ..add(_tone(drum, 60))
    ..add(_zone(81, drum, channels: 2, name: 'Triângulo'))
    ..add(_tone(drum, 4000, channels: 2))
    // A kind the app does not know: skipped, but counted.
    ..title('Flute')
    ..zeros(300)
    ..title('Baixo')
    ..add(_table(133, {}, {132: 1}))
    ..add(_zone(36, shared, number: 1))
    ..title('')
    ..zeros(40);
  void track(int section, String name, int instrument, int volume,
      List<(int, int, int)> notes) {
    out
      ..title(name, '120,000,056')
      ..add(_table(535, {
        0: section, 12: instrument, 159: volume, 531: notes.length * 2, //
      }));
    for (final (start, key, velocity) in notes) {
      out
        ..add(_table(24, {0: 2, 4: 7, 8: key, 12: velocity, 16: start, 20: 250}))
        ..add(_table(24, {0: 1, 4: 7, 8: key, 12: -1, 16: start + 250, 20: -1}));
    }
  }

  track(501, 'Drum', 0, 150, [(0, 36, 120), (500, 81, 90), (1000, 36, 110)]);
  track(501, 'Bass', 2, 60, [(0, 36, 100), (1500, 43, 90)]);
  track(502, 'Drum', 0, 75, [(0, 36, 120)]);
  List<int> record(int id, int parent, String name, int type, int length) {
    final bytes = utf8.encode(name);
    return _table(72, {0: id, 4: parent, 40: type, 48: length}, {
      8: 32,
      for (final (i, byte) in bytes.indexed) 9 + i: byte,
      62: 93,
    });
  }

  out
    ..long(4)
    ..add(record(0, -1, 'Music', 0, 0))
    ..add(record(500, 0, 'Baião de Teste', 0, 1000))
    ..add(record(501, 500, 'Variation 1', 0x120, 4000))
    ..add(record(502, 500, 'Fill 1', 0x130, 2000));
  return Uint8List.fromList(out.all);
}

/// A small Yamaha style: a bar of Main A and of Ending A, a bass written over
/// D minor, and a second bass that only plays under minor chords.
Uint8List _sty() {
  List<int> big(int value, int count) =>
      [for (var i = count - 1; i >= 0; i--) value >> (8 * i) & 255];
  List<int> chunk(String id, List<int> data) =>
      [...ascii.encode(id), ...big(data.length, 4), ...data];
  List<int> marker(int delta, String text) =>
      [...delta < 128 ? [delta] : [delta >> 7 | 128, delta & 127],
        0xFF, 0x06, text.length, ...ascii.encode(text)];
  final track = [
    0, 0xFF, 0x51, 3, ...big(500000, 3), //
    0, 0xFF, 0x58, 4, 4, 2, 24, 8,
    ...marker(0, 'SFF1'),
    ...marker(0, 'SInt'),
    0, 0xB9, 0, 127, 0, 0xC9, 0, //
    0, 0xBA, 7, 90, 0, 0xCA, 33,
    ...marker(0, 'Main A'),
    0, 0x99, 36, 110, 0, 0x9A, 38, 100, 0, 0x9B, 38, 100, //
    96, 0x89, 36, 0, 0, 0x8A, 38, 0, 0, 0x9A, 41, 90, 96, 0x8A, 41, 0,
    0, 0x8B, 38, 0,
    // The rest of the bar: 384 ticks less the 192 gone by.
    ...marker(192, 'Ending A'),
    0, 0x99, 49, 120, 96, 0x89, 49, 0, //
    ...[0x82, 0x20], 0xFF, 0x2F, 0,
  ];
  List<int> rule(int source, int target, int root, int type, int chords) => [
        source, ...ascii.encode('Track   '), target, 0, 0x0F, 0xFF, //
        ...[0, 0, 0, 0, chords], root, type, 0, 1, 7, 0, 127, 1, 0,
      ];
  final casm = chunk('CASM', chunk('CSEG', [
    ...chunk('Sdec', ascii.encode('Main A,Ending A')),
    ...chunk('Ctab', rule(9, 9, 0, 2, 1)),
    ...chunk('Ctab', rule(10, 10, 2, 8, 1)),
    ...chunk('Ctab', rule(11, 10, 0, 8, 0)),
  ]));
  return Uint8List.fromList([
    ...chunk('MThd', [0, 0, 0, 1, 0, 96]),
    ...chunk('MTrk', track),
    ...casm,
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  late ArrangerLibrary library;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('styles');
    library = ArrangerLibrary(root: () async => folder);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  /// Writes [data] as [name], to import it.
  String file(String name, List<int> data) =>
      (File('${folder.path}/$name')..writeAsBytesSync(data)).path;

  test('a .Set brings its rhythms with their notes', () async {
    final pack = await library.import(file('Meus Ritmos.Set', _set()));
    expect(pack.name, 'Meus Ritmos');
    final style = pack.styles.single;
    expect(style.name, 'Baião de Teste');
    expect(style.tempo, 93);
    // 500 to a beat of the tempo: played at 1000, forró ran at twice its speed.
    expect((style.beats, style.beatUnit), (4, 4));
    expect(style.sections.keys, [ArrangerSection.main, ArrangerSection.fill]);

    final main = style.sections[ArrangerSection.main]!;
    expect(main.bars, 2);
    expect(
      [for (final n in main.notes) (n.tick, n.key, style.voices[n.voice].part)],
      unorderedEquals([
        (0, 36, ArrangerPart.drums),
        (0, 36, ArrangerPart.bass),
        (480, 81, ArrangerPart.drums),
        (960, 36, ArrangerPart.drums),
        (1440, 43, ArrangerPart.bass),
      ]),
    );
    expect(main.notes.first.length, 240);
    expect(style.partNames[ArrangerPart.bass], 'Baixo');
    // The kit plays the fill at half the volume, so softer.
    final fill = style.sections[ArrangerSection.fill]!;
    expect(fill.notes.single.velocity, 85);
  });

  test('its sounds become a soundfont', () async {
    final pack = await library.import(file('a.Set', _set()));
    final path = pack.styles.single.soundfont!;
    final presets = await Sf2Parser.parsePresets(path);
    // Numbered as in the file, the unknown one between them left out.
    expect(presets, {
      0: {0: 'Kit Zabumba', 2: 'Baixo'},
    });
    // CI plays it through FluidSynth as well.
    final previews = Platform.environment['GF_PREVIEW_DIR'];
    if (previews == null) return;
    Directory(previews).createSync(recursive: true);
    File(path).copySync('$previews/imported.sf2');
  });

  test('a Yamaha style is written again over C', () async {
    final pack = await library.import(file('Pop.sty', _sty()));
    final style = pack.styles.single;
    expect(style.name, 'Pop');
    expect(style.tempo, 120);
    expect(style.soundfont, isNull);
    expect(style.sections.keys, [ArrangerSection.main, ArrangerSection.ending]);
    final main = style.sections[ArrangerSection.main]!;
    expect(main.bars, 1);
    // The D becomes a C, and the F, its minor third, an E. The rule for minor
    // chords is left out: the arranger makes them itself.
    expect(
      [for (final n in main.notes) (n.tick, n.key, style.voices[n.voice].part)],
      unorderedEquals([
        (0, 36, ArrangerPart.drums),
        (0, 36, ArrangerPart.bass),
        (480, 40, ArrangerPart.bass),
      ]),
    );
    final voices = {for (final v in style.voices) v.part: v};
    expect(voices[ArrangerPart.drums]!.sound, (bank: 128, program: 0));
    expect(voices[ArrangerPart.bass]!.sound, (bank: 0, program: 33));
    expect(voices[ArrangerPart.bass]!.volume, 90);
  });

  test('what is imported is still there the next time', () async {
    final pack = await library.import(file('a.Set', _set()));
    await library.import(file('b.sty', _sty()));
    final again = await library.load();
    expect([for (final p in again) p.name], ['a', 'b']);
    expect(again.first.styles.single.id, pack.styles.single.id);
    expect(
      jsonEncode(again.first.styles.single.toJson()),
      jsonEncode(pack.styles.single.toJson()),
    );
    await library.delete(again.first);
    expect([for (final p in await library.load()) p.name], ['b']);
  });

  test('a file of another kind is refused, and leaves nothing', () async {
    Future<void> refuses(String name, List<int> data, StyleImportProblem why) =>
        expectLater(
          library.import(file(name, data)),
          throwsA(isA<StyleImportException>()
              .having((e) => e.problem, 'problem', why)),
        );
    await refuses('photo.jpg', List.filled(900, 7), StyleImportProblem.unknownFile);
    await refuses('pack.ppf', List.filled(900, 7), StyleImportProblem.pack);
    // Cut in the middle.
    final whole = _set();
    await refuses('cut.Set', whole.sublist(0, whole.length ~/ 2),
        StyleImportProblem.noStyles);
    await refuses('cut.sty', _sty().sublist(0, 40), StyleImportProblem.unknownFile);
    expect(await library.load(), isEmpty);
  });

  test('the arranger plays an imported rhythm with its own sounds', () async {
    SharedPreferences.setMockInitialValues({});
    registerRhythms(['forro']);
    final player = FakeArrangerPlayer();
    final band = FakeBand();
    final arranger = Arranger(player, library: library);
    await arranger.show(band);
    expect(player.style!.id, 'forro');

    final pack = await arranger.import(file('a.Set', _set()));
    final style = pack.styles.single;
    expect(arranger.style, style);
    expect(band.loaded[player.synth], style.soundfont);
    expect(arranger.tempo, 93);
    expect(arranger.has(ArrangerSection.main), isTrue);
    expect(arranger.has(ArrangerSection.ending), isFalse);

    // Its drums are known by their names, each with its level.
    expect([for (final p in arranger.pieces) p.name], ['Bumbo', 'Triângulo']);
    arranger.setLevel(arranger.pieces.first, 25);
    // Half the velocity is a quarter of the sound.
    expect(player.levels[(0, 36)], 50);
    expect(player.levels[(0, 81)], 100);
    arranger.strike(arranger.pieces.last);
    expect(band.struck, [81]);

    // Its levels are its own.
    arranger.setVolume(ArrangerPart.bass, 50);
    final forro = arranger.ownStyles.firstWhere((s) => s.id == 'forro');
    await arranger.choose(forro);
    expect(arranger.volumeOf(ArrangerPart.bass), 100);
    await arranger.choose(style);
    expect(arranger.volumeOf(ArrangerPart.bass), 50);
    expect(arranger.levelOf(arranger.pieces.first), 25);
    arranger.resetLevels();
    expect(player.levels[(0, 36)], 100);

    await arranger.removePack(pack);
    expect(arranger.packs, isEmpty);
    expect(arranger.style!.id, 'forro');
    expect(band.loaded.values, [null]);
    arranger
      ..stop()
      ..dispose();
  });
}
