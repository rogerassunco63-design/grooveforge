// Tests for reading a soundfont's instruments and bringing its file into the
// app, with a file far larger than memory should ever hold.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:grooveforge/services/audio_engine.dart';
import 'package:grooveforge/services/sf2_parser.dart';

/// The bytes of a chunk's name and [size].
List<int> _header(String name, int size) => [
      ...name.codeUnits,
      ...(ByteData(4)..setUint32(0, size, Endian.little)).buffer.asUint8List(),
    ];

/// One preset header.
List<int> _preset(String name, int bank, int program) {
  final bytes = Uint8List(38)..setAll(0, name.codeUnits);
  ByteData.sublistView(bytes)
    ..setUint16(20, program, Endian.little)
    ..setUint16(22, bank, Endian.little);
  return bytes;
}

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('gf_sf2'));
  tearDown(() => temp.deleteSync(recursive: true));

  /// Writes a soundfont whose recordings take [samples] bytes. They are left
  /// as a hole in the file, which takes no room on the disk.
  File soundfont(int samples) {
    final headers = [
      ..._preset('Grand Piano', 0, 0),
      ..._preset('Warm Pad', 0, 89),
      ..._preset('Kit', 128, 0),
      ..._preset('EOP', 0, 0),
    ];
    final list = [
      ...'pdta'.codeUnits,
      ..._header('phdr', headers.length),
      ...headers,
    ];
    final path = p.join(temp.path, 'big.sf2');
    final file = File(path).openSync(mode: FileMode.write);
    file
      ..writeFromSync(_header('RIFF', samples + list.length + 20))
      ..writeFromSync('sfbk'.codeUnits)
      ..writeFromSync(_header('LIST', samples))
      ..writeFromSync('sdta'.codeUnits)
      ..setPositionSync(20 + samples)
      ..writeFromSync(_header('LIST', list.length))
      ..writeFromSync(list)
      ..closeSync();
    return File(path);
  }

  const presets = {
    0: {0: 'Grand Piano', 89: 'Warm Pad'},
    128: {0: 'Kit'},
  };

  test('the presets of a 3 GB soundfont are listed without loading it',
      () async {
    final file = soundfont(3 << 30);
    final before = ProcessInfo.currentRss;
    expect(await Sf2Parser.parsePresets(file.path), presets);
    expect(ProcessInfo.currentRss - before, lessThan(100 << 20));
  });

  test('a file that is no soundfont, or is cut short, has no presets',
      () async {
    final file = File(p.join(temp.path, 'x.sf2'))..writeAsStringSync('hello');
    expect(await Sf2Parser.parsePresets(file.path), isEmpty);
    final cut = soundfont(1000).openSync(mode: FileMode.append)
      ..truncateSync(600);
    cut.closeSync();
    expect(await Sf2Parser.parsePresets(p.join(temp.path, 'big.sf2')), isEmpty);
    expect(await Sf2Parser.parsePresets('${temp.path}/none.sf2'), isEmpty);
  });

  test('a picked copy is moved in, any other file is copied', () async {
    final file = soundfont(1000);
    final size = file.lengthSync();
    final target = p.join(temp.path, 'in.sf2');
    await AudioEngine.bringIn(file, target, isOurCopy: false);
    expect(file.existsSync(), isTrue);
    expect(File(target).lengthSync(), size);

    // Already there: the picker's copy goes all the same.
    await AudioEngine.bringIn(file, target, isOurCopy: true);
    expect(file.existsSync(), isFalse);

    final other = soundfont(2000);
    await AudioEngine.bringIn(other, target, isOurCopy: true);
    expect(other.existsSync(), isFalse);
    expect(await Sf2Parser.parsePresets(target), presets);
  });
}
