import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A trained network, downloaded once: together they would double the size of
/// the app, for those who never use them.
class DownloadedModel {
  /// Describes the network at [path] in the collection of the AudioWeb
  /// project, whose file must be [sha256Hex].
  const DownloadedModel(this.path, this.sha256Hex);

  static const String _source =
      'https://huggingface.co/Andremi/audioweb-models/resolve/main';

  final String path;

  /// What the file must be, byte for byte: it comes from someone else's page.
  final String sha256Hex;

  /// Its name on the device.
  String get fileName => p.posix.basename(path);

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
      final request = await client.getUrl(Uri.parse('$_source/$path'));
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
