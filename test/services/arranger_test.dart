// The arranger without the native library: the chords the left hand makes,
// the styles built from the bundled rhythms, and what each button asks for.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grooveforge/models/arranger_style.dart';
import 'package:grooveforge/models/held_chord.dart';
import 'package:grooveforge/services/arranger.dart';
import 'package:grooveforge/services/arranger_backing.dart';
import 'package:grooveforge/services/arranger_style_builder.dart';
import 'package:grooveforge/services/drum_pattern_parser.dart';

import '../support/fake_arranger.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the chord of the left hand', () {
    String? nameOf(Set<int> keys) => HeldChord.fromKeys(keys)?.name;

    test('three keys and more are read as they are', () {
      expect(nameOf({48, 52, 55}), 'C');
      expect(nameOf({45, 48, 52}), 'Am');
      expect(nameOf({45, 48, 52, 55}), 'Am7');
      expect(nameOf({42, 45, 50}), 'D/F#');
      expect(nameOf({47, 50, 53}), 'Bdim');
    });

    test('one or two keys are shortcuts', () {
      expect(nameOf({43}), 'G');
      expect(nameOf({45, 48}), 'Am');
      expect(nameOf({43, 53}), 'G7');
      expect(nameOf({43, 48}), 'C/G');
      expect(nameOf({}), isNull);
    });

    test('its shape turns C E G B into its own notes', () {
      List<int> notes(HeldChord chord) => [
            for (final step in [0, 4, 7, 11])
              (chord.root + step + chord.shape[step]) % 12,
          ];
      expect(notes(const HeldChord(9, 'm7')), [9, 0, 4, 7]);
      expect(notes(const HeldChord(0, '')), [0, 4, 7, 0]);
      expect(notes(const HeldChord(7, '7')), [7, 11, 2, 5]);
      expect(notes(const HeldChord(11, 'm7b5')), [11, 2, 5, 9]);
      expect(notes(const HeldChord(2, 'sus4')), [2, 7, 9, 2]);
      expect(notes(const HeldChord(0, '5')), [0, 7, 7, 0]);
    });
  });

  test('every bundled rhythm makes a whole style', () {
    final files = Directory('assets/drums').listSync().whereType<File>();
    for (final file in files) {
      final id = file.uri.pathSegments.last.replaceAll('.gfdrum', '');
      final style = ArrangerStyleBuilder.build(
        DrumPatternParser.parse(file.readAsStringSync(), id: id)!,
      );
      expect(style.sections.keys.toSet(), {for (var i = 0; i < 15; i++) i},
          reason: id);
      for (final MapEntry(key: section, :value) in style.sections.entries) {
        final length = value.bars * style.barTicks;
        expect(value.notes, isNotEmpty, reason: '$id section $section');
        expect(value.notes.every((n) => n.tick >= 0 && n.tick < length), isTrue,
            reason: '$id section $section');
      }
      final parts = {
        for (final note in style.sections[ArrangerSection.main]!.notes)
          style.voices[note.voice].part,
      };
      expect(parts, containsAll([ArrangerPart.drums, ArrangerPart.bass]),
          reason: id);
    }
  });

  test('every backing belongs to a rhythm and divides its bar', () {
    for (final id in ArrangerBacking.ids) {
      expect(File('assets/drums/$id.gfdrum').existsSync(), isTrue, reason: id);
      final backing = ArrangerBacking.of(id);
      for (final grid in [
        ...backing.bass,
        ...backing.chords,
        ...backing.picking,
        ...backing.pad,
      ]) {
        expect(grid.length, anyOf(0, 16), reason: '$id: "$grid"');
      }
    }
  });

  group('playing', () {
    late FakeArrangerPlayer player;
    late FakeBand band;
    late Arranger arranger;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      registerRhythms(['forro', 'xote', 'jazz_waltz']);
      player = FakeArrangerPlayer();
      band = FakeBand();
      arranger = Arranger(player, library: testLibrary());
      await arranger.show(band);
    });
    tearDown(() {
      arranger
        ..stop()
        ..dispose();
    });

    test('opens on the first rhythm, with its sounds', () {
      expect(arranger.isReady, isTrue);
      expect(arranger.style!.id, 'forro');
      expect(player.style!.id, 'forro');
      expect(band.sounds[ArrangerPart.drums.index]!.bank, 128);
      expect(arranger.tempo, 100);
    });

    test('the left hand leads and stays silent, the right one sounds', () {
      expect(arranger.takeKey(0x90, 45, 90), isTrue);
      arranger
        ..takeKey(0x90, 48, 90)
        ..takeKey(0x90, 52, 90);
      expect(arranger.chord!.name, 'Am');
      expect(player.chord!.name, 'Am');
      expect(arranger.takeKey(0x90, 72, 90), isFalse);
      // The chord stays when the hand is lifted.
      expect(arranger.takeKey(0x80, 45, 0), isTrue);
      expect(arranger.takeKey(0x80, 72, 0), isFalse);
      expect(arranger.chord!.name, 'Am');
    });

    test('the band is transposed with the instruments', () {
      arranger
        ..takeKey(0x90, 45, 90)
        ..setTranspose(2);
      expect(arranger.chord!.name, 'A');
      expect(player.chord!.name, 'B');
    });

    test('the rhythm waits for the first chord when asked to', () {
      arranger.toggleStartsWithChord();
      expect(player.played, isEmpty);
      arranger.takeKey(0x90, 45, 90);
      expect(player.played, [(ArrangerSection.main, 0)]);
      expect(arranger.startsWithChord, isFalse);
    });

    testWidgets('a variation comes through its fill while playing',
        (tester) async {
      arranger.variation(1);
      expect(player.played, isEmpty);
      arranger.startStop();
      expect(player.played, [(ArrangerSection.main + 1, 1)]);
      await tester.pump(const Duration(milliseconds: 50));
      expect(arranger.isPlaying, isTrue);
      arranger.variation(2);
      expect(player.played.last, (ArrangerSection.fill + 2, 2));
      arranger.startStop();
      expect(arranger.isPlaying, isFalse);
    });

    test('out of the screen and stopped, every key sounds', () {
      arranger.hide();
      expect(arranger.takeKey(0x90, 45, 90), isFalse);
    });

    test('taps set the tempo', () {
      final start = DateTime(2026);
      for (var i = 0; i < 4; i++) {
        arranger.tap(start.add(Duration(milliseconds: 500 * i)));
      }
      expect(arranger.tempo, 120);
    });
  });
}
