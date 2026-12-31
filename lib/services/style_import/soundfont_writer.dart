import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// A recording to put in a soundfont: [frames] frames of 16-bit sound, each of
/// [channels] samples, read when the file is written.
class WriterSample {
  /// Creates a sample whose bytes [read] gives.
  const WriterSample({
    required this.rate,
    required this.channels,
    required this.frames,
    required this.read,
  });

  final int rate;
  final int channels;
  final int frames;

  /// Little-endian samples, the channels interleaved.
  final Uint8List Function() read;
}

/// The keys from [lowKey] to [highKey], played with [sample].
class WriterZone {
  /// Creates a zone where [rootKey] sounds as recorded.
  const WriterZone({
    required this.sample,
    required this.lowKey,
    required this.highKey,
    required this.rootKey,
    this.gain = 1,
    this.pan = 0,
    this.loop,
  });

  final WriterSample sample;
  final int lowKey;
  final int highKey;
  final int rootKey;

  /// Its level: 1 is the loudest a soundfont can do.
  final double gain;

  /// Its place, from -1 (left) to 1.
  final double pan;

  /// The frames repeated while the key is held, or null.
  final (int, int)? loop;
}

/// A sound of the soundfont, on [program] of bank 0.
class WriterPreset {
  /// Creates a preset.
  const WriterPreset({
    required this.program,
    required this.name,
    required this.zones,
    required this.isKit,
  });

  final int program;
  final String name;
  final List<WriterZone> zones;

  /// Whether it is a drum kit, whose sounds ring out when the key is let go.
  final bool isKit;
}

/// Writes an .sf2 file (SoundFont 2.01), the recordings straight from their
/// source to the disk: a set of sounds can be larger than the memory.
class SoundfontWriter {
  SoundfontWriter._(this._presets, this._file);

  final List<WriterPreset> _presets;
  final RandomAccessFile _file;

  /// Silence the format asks for after each recording, in samples.
  static const int _gap = 46;

  /// Where each channel of each recording begins in the sound data.
  final Map<WriterSample, List<int>> _starts = {};
  int _length = 0;

  /// Writes [presets] to [target].
  static void write(File target, List<WriterPreset> presets) {
    final file = target.openSync(mode: FileMode.write);
    try {
      SoundfontWriter._(presets, file)._write();
    } finally {
      file.closeSync();
    }
  }

  void _write() {
    _place();
    final info = _list('INFO', [
      _chunk('ifil', _Bytes()..words([2, 1])),
      _chunk('isng', _Bytes()..text('EMU8000', 8)),
      _chunk('INAM', _Bytes()..text('Imported', 10)),
    ]);
    final tables = _tables();
    final soundBytes = _length * 2;
    final header = _Bytes()
      ..ascii('RIFF')
      ..long(4 + info.length + 20 + soundBytes + tables.length)
      ..ascii('sfbk')
      ..bytes(info)
      ..ascii('LIST')
      ..long(12 + soundBytes)
      ..ascii('sdta')
      ..ascii('smpl')
      ..long(soundBytes);
    _file.writeFromSync(header.done);
    _writeSound();
    _file.writeFromSync(tables);
  }

  /// Gives every recording its place, once each.
  void _place() {
    for (final preset in _presets) {
      for (final zone in preset.zones) {
        _starts.putIfAbsent(zone.sample, () {
          final starts = <int>[];
          for (var c = 0; c < zone.sample.channels; c++) {
            starts.add(_length);
            _length += zone.sample.frames + _gap;
          }
          return starts;
        });
      }
    }
  }

  void _writeSound() {
    final silence = Uint8List(_gap * 2);
    for (final sample in _starts.keys) {
      final all = sample.read();
      for (var c = 0; c < sample.channels; c++) {
        _file
          ..writeFromSync(
              sample.channels == 1 ? all : _channel(all, sample.channels, c))
          ..writeFromSync(silence);
      }
    }
  }

  /// Channel [index] of [all], which interleaves [count] of them.
  static Uint8List _channel(Uint8List all, int count, int index) {
    final out = Uint8List(all.length ~/ count);
    for (var to = 0, from = index * 2; to + 1 < out.length; to += 2) {
      out[to] = all[from];
      out[to + 1] = all[from + 1];
      from += count * 2;
    }
    return out;
  }

  // ─── Tables ───────────────────────────────────────────────────────────────

  // Generators, by their number in the format.
  static const int _pan = 17;
  static const int _release = 38;
  static const int _instrument = 41;
  static const int _keyRange = 43;
  static const int _attenuation = 48;
  static const int _sampleId = 53;
  static const int _sampleModes = 54;
  static const int _rootKey = 58;

  /// Release times in timecents: a quarter of a second, or as good as none.
  static const int _shortRelease = -2400;
  static const int _ringOut = 7000;

  /// What FluidSynth keeps of the attenuation written, as the EMU cards did.
  static const double _emuScale = 0.4;

  Uint8List _tables() {
    final phdr = _Bytes(), pbag = _Bytes(), pgen = _Bytes();
    final inst = _Bytes(), ibag = _Bytes(), igen = _Bytes();
    final shdr = _Bytes();
    // Zones and generators written so far, which the headers point to.
    var bags = 0, generators = 0;
    var sampleCount = 0;
    final numbers = <WriterSample, int>{};
    for (final sample in _starts.keys) {
      numbers[sample] = sampleCount;
      for (final start in _starts[sample]!) {
        _sampleHeader(shdr, sample, start, sampleCount++);
      }
    }
    for (final (index, preset) in _presets.indexed) {
      phdr
        ..text(preset.name, 20)
        ..words([preset.program, 0, index])
        ..long(0)
        ..long(0)
        ..long(0);
      pbag.words([index, 0]);
      pgen.words([_instrument, index]);
      inst
        ..text(preset.name, 20)
        ..words([bags]);
      for (final zone in preset.zones) {
        for (var c = 0; c < zone.sample.channels; c++) {
          ibag.words([generators, 0]);
          generators += _zone(igen, zone, c, numbers[zone.sample]! + c, preset);
          bags++;
        }
      }
    }
    // Each table ends with one more entry, which closes the last.
    phdr
      ..text('EOP', 20)
      ..words([0, 0, _presets.length])
      ..long(0)
      ..long(0)
      ..long(0);
    pbag.words([_presets.length, 0]);
    pgen.words([0, 0]);
    inst
      ..text('EOI', 20)
      ..words([bags]);
    ibag.words([generators, 0]);
    igen.words([0, 0]);
    shdr
      ..text('EOS', 20)
      ..bytes(Uint8List(26));
    final noModulator = _Bytes()..bytes(Uint8List(10));
    return _list('pdta', [
      _chunk('phdr', phdr),
      _chunk('pbag', pbag),
      _chunk('pmod', noModulator),
      _chunk('pgen', pgen),
      _chunk('inst', inst),
      _chunk('ibag', ibag),
      _chunk('imod', noModulator),
      _chunk('igen', igen),
      _chunk('shdr', shdr),
    ]);
  }

  void _sampleHeader(_Bytes out, WriterSample sample, int start, int number) {
    out
      ..text('Sample $number', 20)
      ..long(start)
      ..long(start + sample.frames)
      // The whole of it: each zone moves the loop to its own.
      ..long(start)
      ..long(start + sample.frames)
      ..long(sample.rate)
      ..bytes(Uint8List.fromList([60, 0]))
      // Mono: the two sides of a stereo one are zones of their own.
      ..words([0, 1]);
  }

  /// Writes channel [channel] of [zone] and returns how many generators it
  /// took. The key range comes first and the recording last, by the format.
  int _zone(
    _Bytes out,
    WriterZone zone,
    int channel,
    int sample,
    WriterPreset preset,
  ) {
    final isStereo = zone.sample.channels == 2;
    final place = isStereo ? (channel == 0 ? -1.0 : 1.0) : zone.pan;
    final decibels = -20 * math.log(zone.gain.clamp(0.001, 1)) / math.ln10;
    final generators = <(int, int)>[
      (_keyRange, zone.lowKey | zone.highKey << 8),
      (_pan, (place * 500).round()),
      (_attenuation, (decibels * 10 / _emuScale).round().clamp(0, 1440)),
      (_release, preset.isKit ? _ringOut : _shortRelease),
      (_rootKey, zone.rootKey),
      if (zone.loop case final loop?) ..._loop(zone.sample, loop),
      (_sampleId, sample),
    ];
    for (final (id, value) in generators) {
      out.words([id, value]);
    }
    return generators.length;
  }

  /// The generators that repeat [loop], given as moves from the start and end
  /// of the whole recording: in steps of 32768 frames, then of one.
  static List<(int, int)> _loop(WriterSample sample, (int, int) loop) {
    final fromEnd = sample.frames - loop.$2;
    return [
      (2, loop.$1 % 32768),
      (45, loop.$1 ~/ 32768),
      (3, -(fromEnd % 32768)),
      (50, -(fromEnd ~/ 32768)),
      (_sampleModes, 1),
    ];
  }

  // ─── Chunks ───────────────────────────────────────────────────────────────

  static Uint8List _chunk(String id, _Bytes content) => (_Bytes()
        ..ascii(id)
        ..long(content.length)
        ..bytes(content.done))
      .done;

  static Uint8List _list(String id, List<Uint8List> chunks) {
    final size = chunks.fold(4, (sum, chunk) => sum + chunk.length);
    final out = _Bytes()
      ..ascii('LIST')
      ..long(size)
      ..ascii(id);
    chunks.forEach(out.bytes);
    return out.done;
  }
}

/// Bytes put one after the other, numbers little-endian.
class _Bytes {
  final BytesBuilder _out = BytesBuilder();

  int get length => _out.length;
  Uint8List get done => _out.toBytes();

  void bytes(List<int> all) => _out.add(all);
  void ascii(String text) => _out.add(text.codeUnits);

  /// [text] in [size] bytes, cut or filled with zeros, one at least.
  void text(String text, int size) {
    final all = latin1.encode(String.fromCharCodes(
        [for (final c in text.codeUnits) c < 256 ? c : 63]));
    final out = Uint8List(size);
    out.setRange(0, math.min(all.length, size - 1), all);
    _out.add(out);
  }

  void words(List<int> values) {
    for (final value in values) {
      _out.add([value & 255, value >> 8 & 255]);
    }
  }

  void long(int value) => _out
      .add([value & 255, value >> 8 & 255, value >> 16 & 255, value >> 24 & 255]);
}
