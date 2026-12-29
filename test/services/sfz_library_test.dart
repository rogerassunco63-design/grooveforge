// Tests for SFZ packages: which files count as instruments, in what order, and
// how the engine lists them beside soundfonts.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/services/audio_engine.dart';
import 'package:grooveforge/services/sfz_library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late String package;

  /// Writes [text] as the package's file [name].
  void write(String name, [String text = '<region> sample=a.wav']) {
    File(p.join(package, name))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('gf_sfz');
    package = p.join(temp.path, SfzPackage.folderName, 'Keys v1.2');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test('a package is told from a soundfont by its folder', () {
    expect(SfzPackage.isPackage(package), isTrue);
    expect(SfzPackage.isPackage('/data/soundfonts/piano.sf2'), isFalse);
    expect(SfzPackage.isPackage(null), isFalse);
  });

  test('each .sfz file is a preset, in alphabetical order', () async {
    write('Strings/warm pad.sfz');
    write('Piano.SFZ');
    write('Bass.sfz');
    write('samples/a.wav');
    final read = await SfzPackage.read(package);
    expect(read.presets, {
      0: {0: 'Bass', 1: 'Piano', 2: 'warm pad'},
    });
    expect(p.basename(read.fileOf(bank: 0, program: 1)!), 'Piano.SFZ');
    expect(read.fileOf(bank: 0, program: 3), isNull);
    expect(read.fileOf(bank: 1, program: 0), isNull);
  });

  test('a file that others include is not an instrument', () async {
    write('Piano.sfz', '#include "Parts\\Release.sfz"\n<region> sample=a.wav');
    write('parts/release.sfz');
    final read = await SfzPackage.read(package);
    expect(read.presets, {
      0: {0: 'Piano'},
    });
  });

  test('past 128, presets go on in the next bank', () async {
    for (var i = 0; i < 130; i++) {
      write('${'$i'.padLeft(3, '0')}.sfz');
    }
    final read = await SfzPackage.read(package);
    expect(read.presets[1], {0: '128', 1: '129'});
    expect(p.basename(read.fileOf(bank: 1, program: 1)!), '129.sfz');
  });

  test('the engine lists a package, and deletes it when removed', () async {
    write('Bass.sfz');
    write('Piano.sfz');
    final engine = AudioEngine();
    expect(await engine.loadSoundfont(File(package), save: false), package);
    expect(engine.loadedSoundfonts, [package]);
    engine.channels[0]
      ..soundfontPath = package
      ..program = 40;
    // A program the package lacks gives way to its first, as in a soundfont.
    expect(engine.playablePatch(0), (bank: 0, program: 0));
    expect(engine.programNamesForChannel(0), {0: 'Bass', 1: 'Piano'});
    await engine.unloadSoundfont(package);
    expect(engine.loadedSoundfonts, isEmpty);
    expect(Directory(package).existsSync(), isFalse);
  });

  test('why an import failed reaches the player', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const import = MethodChannel('com.grooveforge/sfz_import');
    messenger
      ..setMockMethodCallHandler(paths, (_) async => temp.path)
      ..setMockMethodCallHandler(import, (call) async {
        expect(call.method, 'pickZip');
        throw PlatformException(code: 'NO_SFZ');
      });
    addTearDown(() => messenger
      ..setMockMethodCallHandler(paths, null)
      ..setMockMethodCallHandler(import, null));
    await expectLater(
      SfzLibrary.pick(zip: true, onProgress: (_) {}),
      throwsA(isA<SfzImportException>().having(
        (e) => e.problem,
        'problem',
        SfzImportProblem.noSfz,
      )),
    );
  });
}
