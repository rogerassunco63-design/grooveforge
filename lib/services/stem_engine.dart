import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Runs the network that splits songs, through `StemPlugin`. A class of its
/// own, so that tests can do without the network.
class StemEngine {
  /// Creates the engine of this device.
  const StemEngine();

  static const MethodChannel _channel = MethodChannel('com.grooveforge/stems');

  /// Whether songs can be split on this platform.
  bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// Memory of the device, in bytes.
  Future<int> totalMemory() async =>
      await _channel.invokeMethod<int>('totalMemory') ?? 0;

  /// Splits [song], a stereo WAV at 44.1 kHz, into [outputs], with the network
  /// at [model]. Reports how far it is through [onProgress], up to 1.
  ///
  /// Returns false when cancelled; throws a [PlatformException] on failure.
  Future<bool> separate({
    required String model,
    required String song,
    required List<String> outputs,
    required ValueChanged<double> onProgress,
  }) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final [done, total] = (call.arguments as List).cast<int>();
      onProgress(done / total);
    });
    try {
      final isDone = await _channel.invokeMethod<bool>('separate', {
        'model': model,
        'song': song,
        'outputs': outputs,
      });
      return isDone ?? false;
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  /// Asks [separate] to stop, which it does within a few seconds.
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}
