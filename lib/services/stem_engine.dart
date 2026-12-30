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

  /// Splits [song], a stereo WAV at 44.1 kHz, into [outputs]. Reports how far
  /// it is through [onProgress], from 0, once the network is ready, to 1. With
  /// [isGentle] it takes longer and warms the phone less.
  ///
  /// Returns false when cancelled; throws a [PlatformException] on failure.
  Future<bool> separate({
    required String song,
    required List<String> outputs,
    required bool isGentle,
    required ValueChanged<double> onProgress,
  }) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final [done, total] = (call.arguments as List).cast<int>();
      onProgress(done / total);
    });
    try {
      final isDone = await _channel.invokeMethod<bool>('separate', {
        'song': song,
        'outputs': outputs,
        'isGentle': isGentle,
      });
      return isDone ?? false;
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  /// Asks [separate] to stop, which it does within a few seconds.
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}
