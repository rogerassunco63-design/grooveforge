import 'downloaded_model.dart';

/// A version of the network that splits songs, downloaded once.
///
/// HTDemucs with six sources, by Meta, MIT, as exported by the AudioWeb
/// project: its spectrograms are computed outside, which takes a third of the
/// memory of the usual export.
class StemModel extends DownloadedModel {
  const StemModel._(super.path, super.sha256Hex);

  /// Hears 7.8 seconds at a time. Takes under 2 GB while it works.
  static const StemModel standard = StemModel._(
    'demucs_htdemucs_6s_s78_fp16w_ca.onnx',
    '05079e586874d966ceb1b8bca286f38f78d5602ed2c51d475a4092839891e0d5',
  );

  /// Hears 3.9 seconds at a time, a little less well, in 1 GB.
  static const StemModel light = StemModel._(
    'demucs_htdemucs_6s_s39_fp16w_ca.onnx',
    '761501fb6448709414eb4ce13d67dbd2866de165c94770c7d893d63b9ba0c2d1',
  );

  /// Memory from which the standard one can be used: Android closes an app
  /// that takes too much of what there is.
  static const int _standardMemory = 7 * 1000 * 1000 * 1000;

  /// The version for a device with [memory] bytes.
  static StemModel forMemory(int memory) =>
      memory >= _standardMemory ? standard : light;

  /// Size of either one, in megabytes, to tell before downloading.
  static const int megabytes = 57;
}
