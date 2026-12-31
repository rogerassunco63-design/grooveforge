import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../models/arranger_style.dart';
import '../models/held_chord.dart';
import 'arranger_player.dart';
import 'desktop_band_native.dart';

/// The arranger through FFI, on Android and Windows: where a band is there
/// for it to play.
class PlatformArrangerPlayer implements ArrangerPlayer {
  late final _Bindings _native = _Bindings();
  Pointer<Void> _arranger = nullptr;

  /// The style loaded last, which the arranger keeps until another is.
  Pointer<Void> _style = nullptr;

  @override
  bool get isSupported => Platform.isAndroid || Platform.isWindows;

  @override
  bool open() {
    if (!isSupported) return false;
    if (_arranger != nullptr) return true;
    if (_native.open() == 0) return false;
    _arranger = _native.arranger();
    return true;
  }

  @override
  void load(ArrangerStyle style, int synth) {
    final native = _native.newStyle(style.barTicks);
    if (native == nullptr) return;
    for (final MapEntry(key: section, :value) in style.sections.entries) {
      _setSection(native, style, section, value);
    }
    for (var i = 0; i < style.voices.length; i++) {
      _native.setPart(native, i, synth, i);
    }
    _native.load(_arranger, native);
    _style = native;
  }

  @override
  void setKey(int voice, int key, int percent) {
    if (_style != nullptr) _native.setKey(_style, voice, key, percent);
  }

  /// Copies the notes of [section] of [style] into the [native] one.
  void _setSection(
    Pointer<Void> native,
    ArrangerStyle style,
    int section,
    ArrangerSectionNotes content,
  ) {
    final events = calloc<_Event>(content.notes.length + 1);
    for (final (index, note) in content.notes.indexed) {
      events[index]
        ..tick = note.tick
        ..length = note.length
        ..part = note.voice
        ..note = note.key
        ..velocity = note.velocity
        ..follows = _followsOf(style.voices[note.voice].part);
    }
    _native.setSection(
        native, section, content.bars, events, content.notes.length);
    calloc.free(events);
  }

  /// `GF_ARR_FIXED`, `GF_ARR_CHORD` or `GF_ARR_BASS`.
  static int _followsOf(ArrangerPart part) => part.isKit
      ? 0
      : part == ArrangerPart.bass
          ? 2
          : 1;

  @override
  void setTempo(double bpm) => _native.setTempo(_arranger, bpm);

  @override
  void setChord(HeldChord chord) {
    final shape = calloc<Int8>(12);
    for (final (index, move) in chord.shape.indexed) {
      shape[index] = move;
    }
    _native.setChord(_arranger, chord.root, chord.bass, shape);
    calloc.free(shape);
  }

  @override
  void play(int section, int main) => _native.play(_arranger, section, main);

  @override
  void stop() => _native.stop(_arranger);

  @override
  int get section => _ask(_native.section, -1);

  @override
  int get waiting => _ask(_native.waiting, -1);

  @override
  int get position => _ask(_native.position, 0);

  /// The answer to [question], or [before] when the arranger is not open.
  int _ask(int Function(Pointer<Void>) question, int before) =>
      _arranger == nullptr ? before : question(_arranger);
}

/// `gf_arr_event`.
final class _Event extends Struct {
  @Int32()
  external int tick;
  @Int32()
  external int length;
  @Uint8()
  external int part;
  @Uint8()
  external int note;
  @Uint8()
  external int velocity;
  @Uint8()
  external int follows;
}

typedef _Handle = Pointer<Void>;

/// The functions of `gf_arranger.h`, looked up once.
class _Bindings {
  final DynamicLibrary _lib = DynamicLibrary.open(
      Platform.isWindows ? DesktopBand.library : 'libnative-lib.so');

  late final open = _lib.lookupFunction<Int32 Function(), int Function()>(
      'gf_native_arranger_open');
  late final arranger = _lib.lookupFunction<_Handle Function(),
      _Handle Function()>('gf_native_arranger');
  late final newStyle = _lib.lookupFunction<_Handle Function(Int32),
      _Handle Function(int)>('gf_arr_style_new');
  late final setSection = _lib.lookupFunction<
      Int32 Function(_Handle, Int32, Int32, Pointer<_Event>, Int32),
      int Function(
          _Handle, int, int, Pointer<_Event>, int)>('gf_arr_style_set');
  late final load = _lib.lookupFunction<Void Function(_Handle, _Handle),
      void Function(_Handle, _Handle)>('gf_arranger_load');
  late final setPart = _lib.lookupFunction<
      Void Function(_Handle, Int32, Int32, Int32),
      void Function(_Handle, int, int, int)>('gf_arr_style_set_part');
  late final setKey = _lib.lookupFunction<
      Void Function(_Handle, Int32, Int32, Int32),
      void Function(_Handle, int, int, int)>('gf_arr_style_set_key');
  late final setTempo = _lib.lookupFunction<Void Function(_Handle, Double),
      void Function(_Handle, double)>('gf_arranger_set_tempo');
  late final setChord = _lib.lookupFunction<
      Void Function(_Handle, Int32, Int32, Pointer<Int8>),
      void Function(_Handle, int, int, Pointer<Int8>)>('gf_arranger_set_chord');
  late final play = _lib.lookupFunction<Void Function(_Handle, Int32, Int32),
      void Function(_Handle, int, int)>('gf_arranger_play');
  late final stop = _lib.lookupFunction<Void Function(_Handle),
      void Function(_Handle)>('gf_arranger_stop');
  late final section = _question('gf_arranger_section');
  late final waiting = _question('gf_arranger_waiting');
  late final position = _question('gf_arranger_position');

  /// A function that answers a number about the arranger.
  int Function(_Handle) _question(String name) => _lib
      .lookupFunction<Int32 Function(_Handle), int Function(_Handle)>(name);
}
