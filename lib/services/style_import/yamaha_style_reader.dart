import 'dart:convert';
import 'dart:typed_data';

import '../../models/arranger_style.dart';
import 'imported_styles.dart';

/// Reads the styles of Yamaha keyboards (.sty, .prs, .sst, .bcs, .fps...).
///
/// A style is a MIDI file whose markers name the sections, followed by a
/// chapter ("CASM") that says how each channel follows the chord. It holds no
/// sounds, only the numbers of the keyboard's own: the nearest of the app's
/// General MIDI ones play instead.
class YamahaStyleReader {
  YamahaStyleReader._(this._data, this._name);

  final Uint8List _data;
  final String _name;

  /// Whether [head], the first bytes of a file, are those of a MIDI file.
  static bool recognises(Uint8List head) =>
      head.length > 4 && latin1.decode(head.sublist(0, 4)) == 'MThd';

  /// Reads the style in [data], called [name] unless it says otherwise.
  static ImportedStyles read(Uint8List data, String name) =>
      ImportedStyles([YamahaStyleReader._(data, name)._read()]);

  late final ByteData _view = ByteData.sublistView(_data);

  /// The sound of each channel, as last set.
  final Map<int, _Sound> _sounds = {};

  /// The notes of each section, by its marker.
  final Map<String, _Marked> _marked = {};
  double _tempo = 100;
  int _beats = 4;
  int _beatUnit = 4;

  ArrangerStyle _read() {
    final division = _view.getUint16(12);
    final trackAt = 8 + _view.getUint32(4);
    final trackEnd = trackAt + 8 + _view.getUint32(trackAt + 4);
    _readTrack(trackAt + 8, trackEnd);
    final rules = _Casm.read(_data, trackEnd);
    final sections = <int, _Marked>{};
    for (final MapEntry(key: marker, :value) in _marked.entries) {
      final section = _sectionOf(marker);
      if (section == null || value.notes.isEmpty) continue;
      sections.putIfAbsent(section, () => value);
    }
    if (!sections.keys.any(ArrangerSection.isMain)) {
      throw const StyleImportException(StyleImportProblem.noStyles);
    }
    return _style(sections, rules, division);
  }

  // ─── The MIDI track ───────────────────────────────────────────────────────

  void _readTrack(int start, int end) {
    var at = start;
    var time = 0;
    var status = 0;
    _Marked? section;
    int number() {
      var value = 0;
      int byte;
      do {
        byte = _data[at++];
        value = value << 7 | byte & 127;
      } while (byte > 127);
      return value;
    }

    while (at < end && at < _data.length) {
      time += number();
      if (_data[at] > 127) status = _data[at++];
      if (status == 0xFF) {
        final type = _data[at++];
        final length = number();
        final text = Uint8List.sublistView(_data, at, at + length);
        at += length;
        if (type == 0x06) {
          section?.end = time;
          final marker = latin1.decode(text).trim();
          section = _marked[marker] ??= _Marked(time);
        } else {
          _readMeta(type, text);
        }
        continue;
      }
      if (status >= 0xF0) {
        final length = number();
        at += length;
        continue;
      }
      final hasTwo = status & 0xF0 != 0xC0 && status & 0xF0 != 0xD0;
      final data1 = _data[at++];
      final data2 = hasTwo ? _data[at++] : 0;
      _readMessage(section, time, status, data1, data2);
    }
    section?.end = time;
  }

  void _readMeta(int type, Uint8List data) {
    if (type == 0x51 && data.length == 3) {
      final micros = data[0] << 16 | data[1] << 8 | data[2];
      if (micros > 0) _tempo = 60e6 / micros;
    } else if (type == 0x58 && data.length >= 2) {
      _beats = data[0];
      _beatUnit = 1 << data[1];
    }
  }

  void _readMessage(
    _Marked? section,
    int time,
    int status,
    int data1,
    int data2,
  ) {
    final channel = status & 15;
    final sound = _sounds[channel] ??= _Sound();
    switch (status & 0xF0) {
      case 0x90 when data2 > 0:
        section?.press(channel, time, data1, data2);
      case 0x80 || 0x90:
        section?.release(channel, time, data1);
      case 0xC0:
        sound.program ??= data1;
      case 0xB0:
        sound.control(data1, data2);
    }
  }

  // ─── The style ────────────────────────────────────────────────────────────

  /// The [ArrangerSection] that [marker] names, or null.
  static int? _sectionOf(String marker) {
    final match = RegExp(r'^(Intro|Main|Fill In|Ending) ([A-D])([A-D])?$')
        .firstMatch(marker);
    if (match == null) return null;
    final rank = match[2]!.codeUnitAt(0) - 65;
    final last = match[3]?.codeUnitAt(0);
    return switch (match[1]!) {
      'Intro' when rank < ArrangerSection.introCount =>
        ArrangerSection.intro + rank,
      'Main' => ArrangerSection.main + rank,
      // "BA" is the break. "AA" leads into A; "AB", of older styles, into B.
      'Fill In' when match[2] == 'B' && match[3] == 'A' =>
        ArrangerSection.breakBar,
      'Fill In' => ArrangerSection.fill + (last == null ? rank : last - 65),
      'Ending' when rank < ArrangerSection.endingCount =>
        ArrangerSection.ending + rank,
      _ => null,
    };
  }

  ArrangerStyle _style(Map<int, _Marked> sections, _Casm rules, int division) {
    final barLength = _beats * 4 * division ~/ _beatUnit;
    final voices = <ArrangerVoice>[];
    final numbers = <(int, ArrangerPart), int>{};
    int? voiceOf(int channel, ArrangerPart part) {
      final known = numbers[(channel, part)];
      if (known != null) return known;
      if (voices.length == ArrangerStyle.maxVoices) return null;
      final sound = _sounds[channel] ?? _Sound();
      voices.add(ArrangerVoice(
        part: part,
        sound: sound.nearest(isKit: part.isKit),
        volume: sound.volume,
        pan: sound.pan,
      ));
      return numbers[(channel, part)] = voices.length - 1;
    }

    final done = <int, ArrangerSectionNotes>{};
    for (final MapEntry(key: section, :value) in sections.entries) {
      final marker =
          _marked.entries.firstWhere((entry) => entry.value == value).key;
      final bars = ((value.end - value.start) / barLength).round();
      final channels = rules.channelsOf(marker, value.notes.keys);
      done[section] = ArrangerSectionNotes(bars < 1 ? 1 : bars, [
        for (final channel in channels)
          if (voiceOf(channel.source, channel.part) case final voice?)
            for (final note in value.notes[channel.source] ?? const <_Note>[])
              if (note.time < value.end)
                ArrangerNote(
                  tick: (note.time - value.start) * kArrangerPpq ~/ division,
                  length: _length(note, value.end) * kArrangerPpq ~/ division,
                  voice: voice,
                  key: channel.keyInC(note.key),
                  velocity: note.velocity,
                ),
      ]);
    }
    return ArrangerStyle(
      id: _name.hashCode.toRadixString(16),
      name: _name,
      beats: _beats,
      beatUnit: _beatUnit,
      tempo: _tempo.roundToDouble(),
      voices: voices,
      sections: done,
    );
  }

  /// How long [note] is held, to the end of its section when never let go.
  static int _length(_Note note, int end) =>
      (note.length ?? end - note.time).clamp(1, 1 << 30);
}

/// What a channel plays with.
class _Sound {
  int? program;
  int _bank = 0;
  int volume = 100;
  int pan = 64;

  void control(int number, int value) {
    switch (number) {
      case 0:
        _bank = value;
      case 7:
        volume = value;
      case 10:
        pan = value;
    }
  }

  /// The banks where Yamaha keeps its drum kits.
  static const Set<int> _kitBanks = {120, 126, 127};

  /// The General MIDI sound nearest to it. Yamaha arranges its other banks
  /// after General MIDI too, program by program.
  BandSound nearest({required bool isKit}) => isKit || _kitBanks.contains(_bank)
      ? (bank: 128, program: 0)
      : (bank: 0, program: program ?? 0);
}

/// A note, whose [length] is unknown until it is released.
class _Note {
  _Note(this.time, this.key, this.velocity);

  final int time;
  final int key;
  final int velocity;
  int? length;
}

/// What lies between two markers.
class _Marked {
  _Marked(this.start) : end = start;

  final int start;
  int end;

  /// The notes, by channel.
  final Map<int, List<_Note>> notes = {};

  void press(int channel, int time, int key, int velocity) {
    release(channel, time, key);
    (notes[channel] ??= []).add(_Note(time, key, velocity));
  }

  void release(int channel, int time, int key) {
    for (final note in notes[channel]?.reversed ?? const <_Note>[]) {
      if (note.key != key || note.length != null) continue;
      note.length = time - note.time;
      return;
    }
  }
}

/// How a channel of the file is played.
class _Channel {
  const _Channel(this.source, this.part, {this.root = 0, this.isMinor = false});

  /// The channel its notes are on.
  final int source;
  final ArrangerPart part;

  /// The chord its notes were written over.
  final int root;
  final bool isMinor;

  /// [key] as it would be written over C major seventh.
  int keyInC(int key) {
    if (part.isKit) return key;
    var step = (key - root) % 12;
    var moved = key - root;
    if (isMinor && step == 3) moved++;
    if (isMinor && (step == 8 || step == 10)) moved++;
    // Down rather than up from the higher roots, as chords are played.
    if (root > 6) moved += 12;
    step = moved;
    return step.clamp(0, 127);
  }
}

/// The chapter of rules. Without one, the channels are those of the keyboard:
/// 9 and 10 drums, 11 the bass, 12 to 16 the accompaniment.
class _Casm {
  _Casm(this._bySection);

  final Map<String, List<_Channel>> _bySection;

  /// The part played on channel [number] (0-based) of the keyboard.
  static ArrangerPart partOf(int number) => switch (number) {
        8 => ArrangerPart.percussion,
        9 => ArrangerPart.drums,
        10 => ArrangerPart.bass,
        11 => ArrangerPart.chords,
        12 => ArrangerPart.picking,
        13 => ArrangerPart.pad,
        14 => ArrangerPart.extra,
        _ => ArrangerPart.extra2,
      };

  /// How each of [present] channels is played in the section [marker].
  List<_Channel> channelsOf(String marker, Iterable<int> present) {
    final rules = _bySection[marker];
    if (rules == null) {
      return [
        for (final channel in present)
          if (channel >= 8) _Channel(channel, partOf(channel)),
      ];
    }
    return rules.where((rule) => present.contains(rule.source)).toList();
  }

  /// Reads the chapter in [data], which follows the track, from [start].
  static _Casm read(Uint8List data, int start) {
    final sections = <String, List<_Channel>>{};
    final view = ByteData.sublistView(data);
    void chunks(int from, int to, void Function(String, int, int) take) {
      var at = from;
      while (at + 8 <= to) {
        final id = latin1.decode(data.sublist(at, at + 4));
        final size = view.getUint32(at + 4);
        final end = at + 8 + size > to ? to : at + 8 + size;
        take(id, at + 8, end);
        at = end;
      }
    }

    chunks(start, data.length, (id, from, to) {
      if (id != 'CASM') return;
      chunks(from, to, (id, from, to) {
        if (id != 'CSEG') return;
        var names = const <String>[];
        final rules = <_Channel, bool>{};
        chunks(from, to, (id, from, to) {
          if (id == 'Sdec') {
            names = latin1.decode(data.sublist(from, to)).split(',');
          } else if ((id == 'Ctab' || id == 'Ctb2') && to - from >= 20) {
            rules[_rule(data, from)] = _playsMajor(data, from);
          }
        });
        for (final name in names) {
          sections[name.trim()] = _onePerPart(rules);
        }
      });
    });
    return _Casm(sections);
  }

  // Places in a rule, from its start: the source channel, its name (8), the
  // channel it plays, whether it can be edited, the roots (2) and the chords
  // (5) that silence it, and the chord it was written over (2).
  static const int _target = 9;
  static const int _lastChordByte = 17;
  static const int _sourceRoot = 18;
  static const int _sourceType = 19;

  static _Channel _rule(Uint8List data, int at) {
    // Minor, with a sixth, a seventh, a flat fifth...
    final type = data[at + _sourceType];
    return _Channel(
      data[at] & 15,
      partOf(data[at + _target] & 15),
      root: data[at + _sourceRoot] % 12,
      isMinor: type >= 8 && type <= 16,
    );
  }

  /// Whether the rule plays under a major chord.
  static bool _playsMajor(Uint8List data, int at) =>
      data[at + _lastChordByte] & 1 != 0;

  /// Several rules can share a channel, one for the major chords and one for
  /// the minor ones. The arranger makes the minor ones out of the major.
  static List<_Channel> _onePerPart(Map<_Channel, bool> rules) {
    final chosen = <ArrangerPart, _Channel>{};
    for (final MapEntry(key: rule, value: isMajor) in rules.entries) {
      if (isMajor || !chosen.containsKey(rule.part)) chosen[rule.part] = rule;
    }
    return chosen.values.toList();
  }
}
