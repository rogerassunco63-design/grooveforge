import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A version of the network that splits songs, downloaded once.
///
/// HTDemucs with six sources, by Meta, MIT, as exported by the AudioWeb
/// project: its spectrograms are computed outside, which takes a third of the
/// memory of the usual export.
class StemModel {
  const StemModel._(this.fileName, this.sha256Hex);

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

  static const String _source =
      'https://huggingface.co/Andremi/audioweb-models/resolve/main';

  final String fileName;

  /// What the file must be, byte for byte: it comes from someone else's page.
  final String sha256Hex;

  Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
    final folder = Directory(p.join(support.path, 'models'));
    await folder.create(recursive: true);
    return File(p.join(folder.path, fileName));
  }

  /// Whether it is already on the device.
  Future<bool> isPresent() async => (await _file()).existsSync();

  /// The path of the network, downloading it if needed. [onProgress] is told
  /// how much is there, up to 1, and [isCancelled] asked whether to go on.
  ///
  /// Returns null when cancelled. Throws an [IOException] when the network
  /// fails or the file is not the one expected.
  Future<String?> fetch({
    required ValueChanged<double> onProgress,
    required ValueGetter<bool> isCancelled,
  }) async {
    final file = await _file();
    if (file.existsSync()) return file.path;
    final draft = File('${file.path}.part');
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('$_source/$fileName'));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('status ${response.statusCode}');
      }
      if (!await _save(response, draft, onProgress, isCancelled)) return null;
      final digest = await sha256.bind(draft.openRead()).first;
      if (digest.toString() != sha256Hex) {
        throw const FileSystemException('not the file expected');
      }
      await draft.rename(file.path);
      return file.path;
    } finally {
      client.close(force: true);
      if (draft.existsSync()) await draft.delete();
    }
  }

  /// Writes [response] to [file]. Returns false when cancelled.
  Future<bool> _save(
    HttpClientResponse response,
    File file,
    ValueChanged<double> onProgress,
    ValueGetter<bool> isCancelled,
  ) async {
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final bytes in response) {
        if (isCancelled()) return false;
        sink.add(bytes);
        received += bytes.length;
        final total = response.contentLength;
        if (total > 0) onProgress(received / total);
      }
      return true;
    } finally {
      await sink.close();
    }
  }
}
