import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../models/arranger_style.dart';
import 'imported_styles.dart';
import 'soundfont_writer.dart';

/// Reads the `.Set` and `.Music` files of the ORG 2024 app: rhythms with the
/// recordings they are played with. See `docs/notes/org_set_format.md`.
///
/// Only what is needed is read: a file can hold hundreds of megabytes of
/// sound.
class OrgSetReader {
  OrgSetReader._(this._file) : _size = _file.lengthSync();

  final RandomAccessFile _file;
  final int _size;

  /// The first bytes of every such file.
  static const String _signature = 'Music Studio Music';

  /// Whether [head], the first bytes of a file, are those of one.
  static bool recognises(Uint8List head) =>
      latin1.decode(head).startsWith(_signature);

  /// Reads [file], which must stay open until the sounds are written.
  static ImportedStyles read(RandomAccessFile file) =>
      OrgSetReader._(file)._read();

  // Lengths of the format's tables, in bytes.
  static const int _styleRecord = 72;
  static const int _trackHeader = 535;
  static const int _eventRecord = 24;
  static const int _instrumentHeader = 133;
  static const int _zoneRecord = 97;

  /// Where the recordings that instruments share begin, after their count.
  static const int _firstShared = 0xc9;

  /// Units of time in a beat of the tempo: a bar of forró, of two beats, is
  /// 1000 long.
  static const int _ppq = 500;

  /// A track's volume that sounds as loud as a part can, in percent, and a
  /// recording's. What is above is held there.
  static const double _fullTrack = 150;
  static const double _fullZone = 150;

  ImportedStyles _read() {
    final records = _styleTable();
    final shared = _sharedRecordings();
    final instruments = _instruments(shared.end);
    final tracks = _tracks(
        instruments.end, _size - records.length * _styleRecord - 4);
    final byStyle = <int, List<_Track>>{};
    for (final track in tracks) {
      (byStyle[track.section] ??= []).add(track);
    }
    final used = <int>{};
    final styles = [
      for (final record in records)
        if (_Builder(record, records, byStyle, instruments.found).build()
            case final style?)
          style,
    ];
    for (final style in styles) {
      used.addAll(style.voices.map((voice) => voice.sound.program));
    }
    return ImportedStyles(styles, presets: [
      for (final program in used.toList()..sort())
        _preset(program, instruments.found[program]!, shared.places, tracks),
    ]);
  }

  // ─── The tables ───────────────────────────────────────────────────────────

  /// The table of styles and their sections, which ends the file: it is found
  /// by its own length, written before it.
  List<_StyleRecord> _styleTable() {
    // Far more than any set has.
    const most = 20000;
    final span = math.min(_size, most * _styleRecord + 4);
    final tail = _bytes(_size - span, span);
    final view = ByteData.sublistView(tail);
    for (var count = 1; count * _styleRecord + 4 <= span; count++) {
      final at = span - count * _styleRecord - 4;
      if (view.getUint32(at, Endian.little) != count) continue;
      final records = [
        for (var i = 0; i < count; i++)
          _StyleRecord(ByteData.sublistView(
              tail, at + 4 + i * _styleRecord, at + 4 + (i + 1) * _styleRecord)),
      ];
      if (records.any((r) => r.isSection)) return records;
    }
    throw const StyleImportException(StyleImportProblem.noStyles);
  }

  /// The recordings that instruments refer to by number, and where they end.
  ({Map<int, int> places, int end}) _sharedRecordings() {
    final count = _long(_firstShared - 4);
    final places = <int, int>{};
    var at = _firstShared;
    for (var i = 0; i < count; i++) {
      // Numbered from 0 here, but from 1 where they are used.
      places[_long(at) + 1] = at + 8;
      at += 8 + _long(at + 4);
      if (at > _size) {
        throw const StyleImportException(StyleImportProblem.unknownFile);
      }
    }
    return (places: places, end: at);
  }

  /// The instruments, by their number, from [start] on.
  ({Map<int, _Instrument> found, int end}) _instruments(int start) {
    final found = <int, _Instrument>{};
    var at = _nextTitle(start, _size)?.at ?? _size;
    for (var number = 0;; number++) {
      final title = _titleAt(at);
      // The next chapter of the file opens with a title without a name.
      if (title == null || title.name.isEmpty) break;
      final instrument = _instrument(title);
      found[number] = instrument;
      if (_titleAt(instrument.end) != null) {
        at = instrument.end;
        continue;
      }
      // A kind that is not known: its sounds are left out, not the others.
      found[number] = _Instrument(title.name, const [], instrument.end);
      final next = _nextTitle(title.end, _size);
      if (next == null) break;
      at = next.at;
    }
    return (found: found, end: at);
  }

  /// The instrument under [title].
  _Instrument _instrument(_Title title) {
    final count = _bytes(title.end + _instrumentHeader - 1, 1)[0];
    final zones = <_Zone>[];
    var at = title.end + _instrumentHeader;
    for (var i = 0; i < count && at + _zoneRecord <= _size; i++) {
      final zone = _Zone(
        ByteData.sublistView(_bytes(at, _zoneRecord)),
        at + _zoneRecord,
      );
      zones.add(zone);
      at += _zoneRecord + (zone.isShared ? 0 : zone.byteCount);
    }
    return _Instrument(title.name, zones, at);
  }

  /// The tracks between [start] and [end].
  List<_Track> _tracks(int start, int end) {
    final tracks = <_Track>[];
    var title = _nextTitle(start, end);
    while (title != null) {
      final track = _track(title, end);
      if (track != null) tracks.add(track);
      final next = track?.end ?? title.end;
      // One follows another, but for a few bytes where a chapter begins.
      title = _titleAt(next) ?? _nextTitle(next, end);
      if (title != null && title.at >= end) break;
    }
    return tracks;
  }

  /// The track under [title], or null for a table of another kind.
  _Track? _track(_Title title, int limit) {
    if (title.end + _trackHeader > limit) return null;
    final header = ByteData.sublistView(_bytes(title.end, _trackHeader));
    final count = header.getUint32(_trackHeader - 4, Endian.little);
    final end = title.end + _trackHeader + count * _eventRecord;
    if (end > limit) return null;
    return _Track(
      title.name,
      header,
      ByteData.sublistView(
          _bytes(title.end + _trackHeader, count * _eventRecord)),
      end,
    );
  }

  // ─── Titles ───────────────────────────────────────────────────────────────

  /// How every title goes on after its name: the version of the app. A name
  /// holds no control character, or sound would be taken for one.
  static final RegExp _version =
      RegExp(r'^([^\x00-\x1f]*)\r\d+(\.\d+)+\r?');

  /// The title that begins at [at], or null when there is none.
  _Title? _titleAt(int at) {
    if (at < 0 || at + 8 > _size) return null;
    final length = _long(at);
    if (length < 6 || length > 200 || at + 4 + length > _size) return null;
    final text = utf8.decode(_bytes(at + 4, length), allowMalformed: true);
    final match = _version.firstMatch(text);
    return match == null ? null : _Title(match[1]!.trim(), at, at + 4 + length);
  }

  /// The first title with a name between [from] and [to].
  _Title? _nextTitle(int from, int to) {
    const step = 1 << 20;
    // A title across two steps is found in the second.
    const overlap = 256;
    for (var base = from; base < to; base += step - overlap) {
      final block = _bytes(base, math.min(step, to - base));
      for (var i = 4; i + 4 < block.length; i++) {
        // "\r", a digit, a dot: a version.
        if (block[i] != 13 || block[i + 2] != 46 || !_isDigit(block[i + 1])) {
          continue;
        }
        final title = _titleAround(base, block, i);
        if (title != null) return title;
      }
      if (base + step >= to) break;
    }
    return null;
  }

  static bool _isDigit(int byte) => byte >= 48 && byte <= 57;

  /// The title whose name ends at [mark] of [block], which begins at [base].
  _Title? _titleAround(int base, Uint8List block, int mark) {
    for (var start = mark - 1; start >= 4 && mark - start < 80; start--) {
      final length = block[start - 4];
      final isLength = length > mark - start &&
          block[start - 3] == 0 &&
          block[start - 2] == 0 &&
          block[start - 1] == 0;
      if (!isLength) continue;
      final title = _titleAt(base + start - 4);
      if (title != null && title.name.isNotEmpty) return title;
    }
    return null;
  }

  // ─── Sounds ───────────────────────────────────────────────────────────────

  /// The sounds of [instrument], for the soundfont.
  WriterPreset _preset(
    int program,
    _Instrument instrument,
    Map<int, int> shared,
    List<_Track> tracks,
  ) {
    final isKit =
        tracks.any((track) => track.instrument == program && track.part.isKit);
    final zones = [
      for (final zone in instrument.zones)
        if (zone.isShared ? shared.containsKey(zone.number) : true) zone,
    ]..sort((a, b) => a.key.compareTo(b.key));
    final samples = <int, WriterSample>{};
    return WriterPreset(
      program: program,
      name: instrument.name,
      isKit: isKit,
      zones: [
        for (final (i, zone) in zones.indexed)
          WriterZone(
            sample: samples.putIfAbsent(
              zone.isShared ? shared[zone.number]! : zone.start,
              () => _sample(
                  zone, zone.isShared ? shared[zone.number]! : zone.start),
            ),
            // A drum has its own key. A note takes the recording under it.
            lowKey: isKit || i > 0 ? zone.key : 0,
            highKey: isKit
                ? zone.key
                : i + 1 < zones.length
                    ? math.max(zone.key, zones[i + 1].key - 1)
                    : 127,
            rootKey: zone.key,
            gain: zone.volume / _fullZone,
            pan: zone.pan / 100,
            loop: isKit ? null : zone.loop,
          ),
      ],
    );
  }

  WriterSample _sample(_Zone zone, int at) => WriterSample(
        rate: zone.rate,
        channels: zone.channels,
        frames: zone.frames,
        read: () => _bytes(at, zone.byteCount),
      );

  // ─── Bytes ────────────────────────────────────────────────────────────────

  Uint8List _bytes(int at, int count) {
    _file.setPositionSync(at);
    final bytes = _file.readSync(count);
    if (bytes.length < count) {
      throw const StyleImportException(StyleImportProblem.unknownFile);
    }
    return bytes;
  }

  int _long(int at) =>
      ByteData.sublistView(_bytes(at, 4)).getUint32(0, Endian.little);
}

/// A name in the file, from [at] to [end].
class _Title {
  const _Title(this.name, this.at, this.end);

  final String name;
  final int at;
  final int end;
}

/// An instrument, whose table ends at [end].
class _Instrument {
  const _Instrument(this.name, this.zones, this.end);

  final String name;
  final List<_Zone> zones;
  final int end;
}

/// A recording of an instrument.
class _Zone {
  /// Reads the zone [data]; unless it is shared, its sound is at [start].
  _Zone(ByteData data, this.start)
      : key = data.getUint8(0),
        channels = data.getUint8(36) == 2 ? 2 : 1,
        rate = data.getUint32(37, Endian.little),
        number = data.getUint32(41, Endian.little),
        frames = data.getUint32(45, Endian.little),
        name = _nameIn(data),
        volume = data.getInt32(53, Endian.little),
        pan = data.getInt32(57, Endian.little),
        _isLooped = data.getInt32(69, Endian.little) == 2,
        _loopStart = data.getInt32(73, Endian.little),
        _loopEnd = data.getInt32(77, Endian.little);

  static String _nameIn(ByteData data) {
    final bytes = Uint8List.sublistView(data, 2, 33);
    final end = bytes.indexOf(0);
    return utf8
        .decode(bytes.sublist(0, end == -1 ? bytes.length : end),
            allowMalformed: true)
        .trim();
  }

  final int start;
  final String name;

  /// The key at which it sounds as recorded.
  final int key;
  final int channels;
  final int rate;

  /// The number of the shared recording it plays, or 0 for one of its own.
  final int number;
  final int frames;

  /// Percent, 100 as recorded.
  final int volume;

  /// From -100 (left) to 100.
  final int pan;
  final bool _isLooped;
  final int _loopStart;
  final int _loopEnd;

  bool get isShared => number != 0;
  int get byteCount => frames * channels * 2;

  /// The frames repeated while the key is held, or null.
  (int, int)? get loop {
    final isRight = _isLooped &&
        _loopStart >= 0 &&
        _loopEnd > _loopStart + 8 &&
        _loopEnd < frames;
    return isRight ? (_loopStart, _loopEnd + 1) : null;
  }
}

/// A line of the table of styles: a style, or one of its sections.
class _StyleRecord {
  _StyleRecord(this._data);

  final ByteData _data;

  int get id => _data.getUint32(0, Endian.little);
  int get parent => _data.getUint32(4, Endian.little);

  /// What it is for: 0x110 the first intro, 0x120 the first variation...
  int get type => _data.getUint16(40, Endian.little);
  int get length => _data.getUint32(48, Endian.little);
  int get tempo => _data.getUint8(62);

  String get name {
    final bytes = Uint8List.sublistView(_data, 9, 40);
    final end = bytes.indexOf(0);
    return utf8
        .decode(bytes.sublist(0, end == -1 ? bytes.length : end),
            allowMalformed: true)
        .trim();
  }

  bool get isSection => section != null;

  /// The [ArrangerSection] it is, or null.
  int? get section {
    final rank = type & 15;
    return switch (type >> 4) {
      0x11 when rank < ArrangerSection.introCount =>
        ArrangerSection.intro + rank,
      0x12 when rank < ArrangerSection.mainCount => ArrangerSection.main + rank,
      0x13 when rank < ArrangerSection.mainCount => ArrangerSection.fill + rank,
      0x14 when rank == 0 => ArrangerSection.breakBar,
      0x15 when rank < ArrangerSection.endingCount =>
        ArrangerSection.ending + rank,
      _ => null,
    };
  }
}

/// What one instrument plays in one section.
class _Track {
  _Track(this.name, this._header, this._events, this.end);

  final String name;
  final ByteData _header;
  final ByteData _events;
  final int end;

  /// The id of the section it belongs to.
  int get section => _header.getUint32(0, Endian.little);
  int get instrument => _header.getUint32(12, Endian.little);

  /// Percent.
  int get volume => _header.getInt32(159, Endian.little);

  /// From -100 to 100.
  int get pan => _header.getInt32(163, Endian.little);

  /// The part it is, by the name the app gives it.
  ArrangerPart get part {
    if (name.startsWith('Drum')) return ArrangerPart.drums;
    if (name.startsWith('Perc')) return ArrangerPart.percussion;
    if (name.startsWith('Bass')) return ArrangerPart.bass;
    const accompaniment = [
      ArrangerPart.chords,
      ArrangerPart.picking,
      ArrangerPart.pad,
      ArrangerPart.extra,
      ArrangerPart.extra2,
    ];
    final digit = RegExp(r'\d').firstMatch(name)?[0];
    final rank = int.parse(digit ?? '1').clamp(1, accompaniment.length);
    return accompaniment[rank - 1];
  }

  /// Its notes: (start, length, key, velocity). Releases have records of their
  /// own, which say nothing more.
  Iterable<(int, int, int, int)> get notes sync* {
    const noteType = 2;
    const size = OrgSetReader._eventRecord;
    for (var at = 0; at + size <= _events.lengthInBytes; at += size) {
      if (_events.getInt32(at, Endian.little) != noteType) continue;
      yield (
        _events.getInt32(at + 16, Endian.little),
        _events.getInt32(at + 20, Endian.little),
        _events.getInt32(at + 8, Endian.little),
        _events.getInt32(at + 12, Endian.little),
      );
    }
  }
}

/// Puts one style together from its sections and their tracks.
class _Builder {
  _Builder(this._style, this._all, this._tracks, this._instruments);

  final _StyleRecord _style;
  final List<_StyleRecord> _all;
  final Map<int, List<_Track>> _tracks;
  final Map<int, _Instrument> _instruments;

  /// The voices found so far, with the loudest volume each has.
  final List<_VoiceDraft> _voices = [];

  /// The style, or null when the record is not one that plays.
  ArrangerStyle? build() {
    if (_style.section != null || _style.id == 0) return null;
    final sections = [
      for (final record in _all)
        if (record.parent == _style.id &&
            record.section != null &&
            record.length > 0)
          record,
    ];
    final heard = sections.where(_hasNotes);
    if (!heard.any((r) => ArrangerSection.isMain(r.section!))) return null;
    heard.expand(_tracksOf).forEach(_voiceOf);
    final beats = _beats(heard);
    return ArrangerStyle(
      id: _style.id.toRadixString(16),
      name: _style.name,
      beats: beats,
      beatUnit: 4,
      tempo: _tempo(heard),
      voices: [for (final voice in _voices) voice.done],
      sections: {
        for (final record in heard) record.section!: _section(record, beats),
      },
      partNames: {
        for (final voice in _voices.reversed)
          voice.part: _instruments[voice.instrument]!.name,
      },
      keyNames: {
        for (final voice in _voices.reversed)
          if (voice.part.isKit)
            voice.part: {
              for (final zone in _instruments[voice.instrument]!.zones)
                if (zone.name.length > 1) zone.key: zone.name,
            },
      },
    );
  }

  /// The tracks of [record] whose instrument could be read.
  Iterable<_Track> _tracksOf(_StyleRecord record) =>
      (_tracks[record.id] ?? const []).where((track) =>
          track.volume > 0 &&
          (_instruments[track.instrument]?.zones.isNotEmpty ?? false));

  bool _hasNotes(_StyleRecord record) =>
      _tracksOf(record).any((track) => track.notes.isNotEmpty);

  /// The meter is not written: it is told by the lengths of the sections, all
  /// of them whole bars.
  static int _beats(Iterable<_StyleRecord> sections) {
    bool all(int beats) => sections
        .every((r) => r.length % (beats * OrgSetReader._ppq) == 0);
    for (final beats in [4, 2, 3]) {
      if (all(beats)) return beats;
    }
    return 1;
  }

  static double _tempo(Iterable<_StyleRecord> sections) {
    final written = sections.map((r) => r.tempo).where((t) => t >= 30);
    return written.isEmpty ? 100 : written.first.toDouble();
  }

  /// The number of the voice that plays [track], or null when all are taken.
  int? _voiceOf(_Track track) {
    final part = track.part, instrument = track.instrument;
    final same = _voices.indexWhere((v) =>
        v.part == part && v.instrument == instrument && v.pan == track.pan);
    if (same != -1) {
      _voices[same].volume = math.max(_voices[same].volume, track.volume);
      return same;
    }
    if (_voices.length < ArrangerStyle.maxVoices) {
      _voices.add(_VoiceDraft(part, instrument, track.pan, track.volume));
      return _voices.length - 1;
    }
    // No channel left: from another place, rather than not at all.
    final near = _voices
        .indexWhere((v) => v.part == part && v.instrument == instrument);
    return near == -1 ? null : near;
  }

  ArrangerSectionNotes _section(_StyleRecord record, int beats) =>
      ArrangerSectionNotes(record.length ~/ (beats * OrgSetReader._ppq), [
        for (final track in _tracksOf(record))
          if (_voiceOf(track) case final voice?)
            for (final (start, length, key, velocity) in track.notes)
              if (start >= 0 && start < record.length && key < 128)
                ArrangerNote(
                  tick: _ticks(start),
                  length: math.max(1, _ticks(length)),
                  voice: voice,
                  key: key,
                  velocity: _velocity(velocity, track.volume, voice),
                ),
      ]);

  static int _ticks(int time) => time * kArrangerPpq ~/ OrgSetReader._ppq;

  /// A track quieter here than elsewhere plays softer: its channel keeps one
  /// volume. Loudness goes with the square of the velocity.
  int _velocity(int velocity, int volume, int voice) =>
      (velocity * math.sqrt(math.min(1, volume / _voices[voice].volume)))
          .round()
          .clamp(1, 127);
}

/// A voice while its volume is still being found.
class _VoiceDraft {
  _VoiceDraft(this.part, this.instrument, this.pan, this.volume);

  final ArrangerPart part;
  final int instrument;
  final int pan;
  int volume;

  ArrangerVoice get done => ArrangerVoice(
        part: part,
        sound: (bank: 0, program: instrument),
        // A MIDI volume is heard squared.
        volume:
            (127 * math.sqrt(math.min(1, volume / OrgSetReader._fullTrack)))
                .round(),
        pan: (64 + pan * 63 / 100).round().clamp(0, 127),
      );
}
