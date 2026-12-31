import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// The soundfonts the arranger's band plays on a computer
/// (`native_audio/gf_band.h`). On Android they are on the audio bus instead.
class DesktopBand {
  DesktopBand._();

  static final DesktopBand instance = DesktopBand._();

  /// The library that holds the band and the arranger, on Windows.
  static const String library = 'audio_input.dll';

  /// The rate the desktop audio device is opened at.
  static const double _sampleRate = 48000;

  bool get isSupported => Platform.isWindows;

  late final DynamicLibrary _lib = DynamicLibrary.open(library);

  late final _unload = _lib.lookupFunction<Void Function(Int32),
      void Function(int)>('gf_band_unload');
  late final _program = _lib.lookupFunction<
      Void Function(Int32, Int32, Int32, Int32),
      void Function(int, int, int, int)>('gf_band_program');
  late final _control = _lib.lookupFunction<
      Void Function(Int32, Int32, Int32, Int32),
      void Function(int, int, int, int)>('gf_band_control');
  late final _note = _lib.lookupFunction<
      Void Function(Int32, Int32, Int32, Int32),
      void Function(int, int, int, int)>('gf_band_note');
  late final _gain = _lib.lookupFunction<Void Function(Float),
      void Function(double)>('gf_band_set_gain');

  /// Loads the soundfont at [path] and returns its number, or -1. Away from
  /// the interface: a set of sounds can take seconds.
  Future<int> load(String path, double gain) =>
      Isolate.run(() => _load(path, gain));

  static int _load(String path, double gain) {
    final load = DynamicLibrary.open(library).lookupFunction<
        Int32 Function(Pointer<Utf8>, Float, Float),
        int Function(Pointer<Utf8>, double, double)>('gf_band_load');
    final native = path.toNativeUtf8();
    try {
      return load(native, _sampleRate, gain);
    } finally {
      calloc.free(native);
    }
  }

  void unload(int id) => _unload(id);

  void setProgram(int id, int channel, int bank, int program) =>
      _program(id, channel, bank, program);

  void setControl(int id, int channel, int control, int value) =>
      _control(id, channel, control, value);

  /// Presses [key], or releases it when [velocity] is 0.
  void playNote(int id, int channel, int key, int velocity) =>
      _note(id, channel, key, velocity);

  void setGain(double gain) => _gain(gain);

  /// The address of the function that renders the band, for the audio device.
  int get renderAddress => _lib
      .lookup<NativeFunction<Void Function(Pointer<Float>, Pointer<Float>, Int32)>>(
          'gf_band_render_block')
      .address;
}
