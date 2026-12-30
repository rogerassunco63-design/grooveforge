import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'downloaded_model.dart';
import 'song_hearing.dart';

/// Runs the networks that listen to songs, through `SongAnalysisPlugin`. A
/// class of its own, so that tests can do without them.
class SongAnalysisEngine {
  /// Creates the engine of this device.
  const SongAnalysisEngine();

  static const MethodChannel _channel =
      MethodChannel('com.grooveforge/song_analysis');

  /// "Beat This!", by the CPJKU, MIT: finds the beats and the bars.
  static const DownloadedModel beatModel = DownloadedModel(
    'analysis/beat_this_small.onnx',
    '6d9e1b3ebdb953b0bacf6755e6fa421e04e74709cdbe4abcc6f0e4b432c89f09',
  );

  /// BTC, by Park and others, MIT: finds the chords.
  static const DownloadedModel chordModel = DownloadedModel(
    'analysis/btc_large_voca.onnx',
    '3576d3a52628e130252af8b70378dbbd2f678efe27c9dd520930d671055bad2a',
  );

  /// The rate both know, in one channel.
  static const int rate = 22050;

  /// Whether songs can be listened to on this platform.
  bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// Has the networks at [beats] and [chords] listen to [song], a mono WAV at
  /// [rate], and looks for the bass in it and in [bassTrack], the bass alone. Throws a [PlatformException] on failure.
  Future<SongHearing> listen({
    required String beats,
    required String chords,
    required String song,
    String? bassTrack,
  }) async {
    final answer = await _channel.invokeMapMethod<String, Object>('analyse', {
      'beatModel': beats,
      'chordModel': chords,
      'song': song,
      'bassTrack': bassTrack,
    });
    return SongHearing(
      beats: answer!['beats']! as Float32List,
      downbeats: answer['downbeats']! as Float32List,
      chords: answer['chords']! as Float32List,
      bass: answer['bass']! as Float32List,
    );
  }
}
