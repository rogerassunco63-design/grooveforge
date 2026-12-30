import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'platform_media_decoder.dart';
import 'song_audio.dart';

/// The bus slot of the song player, OBOE_BUS_SLOT_SONG.
const int _busSlot = 116;

/// The engine through FFI. On Android only for now: elsewhere the instruments
/// do not go through the audio bus it plays on.
class PlatformSongAudio implements SongAudio {
  @override
  bool get isSupported => Platform.isAndroid;

  late final _Bindings _native = _Bindings();

  @override
  int get sampleRate {
    _native.startOutput(48000);
    return _native.outputRate();
  }

  @override
  Future<bool> decode(
    String source,
    String target,
    int rate, {
    int channels = 2,
  }) async {
    if (source.endsWith(SongAudio.packedExtension)) {
      return _decodePacked(source, target, rate, channels);
    }
    if (await _convert(source, target, rate, channels)) return true;
    // Not MP3, WAV or FLAC: Android may know it (M4A, OGG). It writes a WAV
    // at the file's own rate, which is then converted like any other.
    final halfway = '$target.decoded';
    final decoded = await PlatformMediaDecoder.decodeToWav(source, halfway);
    if (decoded == null || decoded.frames <= 0) return false;
    final converted = await _convert(halfway, target, rate, channels);
    await File(halfway).delete();
    return converted;
  }

  static Future<bool> _decodePacked(
    String source,
    String target,
    int rate,
    int channels,
  ) async {
    final whole = '$target.unpacked';
    if (!await Isolate.run(() => _unpack(source, whole))) return false;
    final converted = await _convert(whole, target, rate, channels);
    await File(whole).delete();
    return converted;
  }

  @override
  Future<bool> pack(String source, String target) async {
    // The one rate the codec knows.
    final whole = '$target.wav';
    if (!await _convert(source, whole, 48000, 2)) return false;
    final isPacked = await Isolate.run(() => _pack(whole, target));
    await File(whole).delete();
    return isPacked;
  }

  /// Bits a second for one stereo instrument: beyond, no one hears a change.
  static const int _bitrate = 128000;

  static bool _pack(String source, String target) {
    final pack = DynamicLibrary.open('libnative-lib.so').lookupFunction<
        Int64 Function(Pointer<Utf8>, Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, Pointer<Utf8>, int)>('gf_opus_pack');
    return using((arena) {
      final from = source.toNativeUtf8(allocator: arena);
      final to = target.toNativeUtf8(allocator: arena);
      return pack(from, to, _bitrate) > 0;
    });
  }

  static bool _unpack(String source, String target) {
    final unpack = DynamicLibrary.open('libnative-lib.so').lookupFunction<
        Int64 Function(Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Utf8>, Pointer<Utf8>)>('gf_opus_unpack');
    return using((arena) {
      final from = source.toNativeUtf8(allocator: arena);
      final to = target.toNativeUtf8(allocator: arena);
      return unpack(from, to) > 0;
    });
  }

  /// Runs [_toWav] in an isolate of its own. Static, or the closure would take
  /// the library handles along, which cannot leave theirs.
  static Future<bool> _convert(
    String source,
    String target,
    int rate,
    int channels,
  ) =>
      Isolate.run(() => _toWav(source, target, rate, channels));

  /// Runs the app's own decoder, which takes a second or two.
  static bool _toWav(String source, String target, int rate, int channels) {
    final convert = DynamicLibrary.open('libaudio_input.so').lookupFunction<
        Int64 Function(Pointer<Utf8>, Pointer<Utf8>, Int32, Int32),
        int Function(Pointer<Utf8>, Pointer<Utf8>, int, int)>('gf_media_to_wav');
    return using((arena) {
      final from = source.toNativeUtf8(allocator: arena);
      final to = target.toNativeUtf8(allocator: arena);
      return convert(from, to, rate, channels) > 0;
    });
  }

  @override
  int open(List<String> paths, int rate) {
    _native.joinBus();
    return using((arena) {
      final names = arena<Pointer<Utf8>>(paths.length);
      for (final (index, path) in paths.indexed) {
        names[index] = path.toNativeUtf8(allocator: arena);
      }
      return _native.open(names, paths.length, rate);
    });
  }

  @override
  void close() => _native.close();
  @override
  void play() => _native.play();
  @override
  void pause() => _native.pause();
  @override
  void seek(int frame) => _native.seek(frame);
  @override
  bool get isPlaying => _native.isPlaying() != 0;
  @override
  bool get hasEnded => _native.hasEnded() != 0;
  @override
  int get position => _native.position();
  @override
  void setVolume(double gain) => _native.setVolume(gain);
  @override
  void setTrack(int index, double left, double right) =>
      _native.setTrack(index, left, right);
  @override
  double takePeak(int index) => _native.takePeak(index);
  @override
  void setStretch(double speed, int semitones) =>
      _native.setStretch(speed, semitones.toDouble());
  @override
  void setLoop(int start, int end) => _native.setLoop(start, end);
}

/// Signature of the functions the audio bus calls.
typedef _Render = Void Function(
    Pointer<Float>, Pointer<Float>, Int32, Pointer<Void>);

/// The C functions, looked up once.
class _Bindings {
  final DynamicLibrary _lib = DynamicLibrary.open('libnative-lib.so');

  late final startOutput = _lib.lookupFunction<Void Function(Int32),
      void Function(int)>('oboe_stream_start');
  late final outputRate =
      _lib.lookupFunction<Int32 Function(), int Function()>(
          'oboe_stream_get_sample_rate');
  late final open = _lib.lookupFunction<
      Int64 Function(Pointer<Pointer<Utf8>>, Int32, Int32),
      int Function(Pointer<Pointer<Utf8>>, int, int)>('gf_player_open');
  late final close = _command('gf_player_close');
  late final play = _command('gf_player_play');
  late final pause = _command('gf_player_pause');
  late final seek = _lib.lookupFunction<Void Function(Int64),
      void Function(int)>('gf_player_seek');
  late final isPlaying = _question('gf_player_is_playing');
  late final hasEnded = _question('gf_player_has_ended');
  late final position = _lib.lookupFunction<Int64 Function(), int Function()>(
      'gf_player_position');
  late final setVolume = _lib.lookupFunction<Void Function(Float),
      void Function(double)>('gf_player_set_volume');
  late final setTrack = _lib.lookupFunction<Void Function(Int32, Float, Float),
      void Function(int, double, double)>('gf_player_set_track');
  late final takePeak = _lib.lookupFunction<Float Function(Int32),
      double Function(int)>('gf_player_take_peak');
  late final setStretch = _lib.lookupFunction<Void Function(Float, Float),
      void Function(double, double)>('gf_player_set_stretch');
  late final setLoop = _lib.lookupFunction<Void Function(Int64, Int64),
      void Function(int, int)>('gf_player_set_loop');

  void Function() _command(String name) =>
      _lib.lookupFunction<Void Function(), void Function()>(name);

  int Function() _question(String name) =>
      _lib.lookupFunction<Int32 Function(), int Function()>(name);

  bool _isOnBus = false;

  /// Has the audio bus play the song along with the instruments. Once: with
  /// no song open, it adds silence at no cost.
  void joinBus() {
    if (_isOnBus) return;
    _lib.lookupFunction<
        Void Function(Pointer<NativeFunction<_Render>>, Pointer<Void>, Int32),
        void Function(Pointer<NativeFunction<_Render>>, Pointer<Void>,
            int)>('oboe_stream_add_source')(
      _lib.lookup<NativeFunction<_Render>>('gf_player_render'),
      nullptr,
      _busSlot,
    );
    _isOnBus = true;
  }
}
