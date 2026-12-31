import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/arranger_style.dart';
import 'style_import/imported_styles.dart';
import 'style_import/org_set_reader.dart';
import 'style_import/soundfont_writer.dart';
import 'style_import/yamaha_style_reader.dart';

/// A file the player brought in: its rhythms, in a folder of the app.
class StylePack {
  /// Creates the pack kept in [folder].
  const StylePack(this.folder, this.styles);

  final String folder;
  final List<ArrangerStyle> styles;

  String get name => p.basename(folder);
}

/// The rhythms the player imported. They stay on the device, in the app's own
/// folder, and nothing of them is ever sent.
class ArrangerLibrary {
  /// Creates a library kept in the folder that [root] gives.
  ArrangerLibrary({Future<Directory> Function()? root})
      : _root = root ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _root;

  static const String _stylesFile = 'styles.json';
  static const String _soundsFile = 'sounds.sf2';

  Future<Directory> get _folder async =>
      Directory(p.join((await _root()).path, 'arranger_styles'));

  /// Reads every pack. One that cannot be read is left out.
  Future<List<StylePack>> load() async {
    final folder = await _folder;
    if (!folder.existsSync()) return [];
    final packs = <StylePack>[];
    for (final entry in folder.listSync().whereType<Directory>()) {
      try {
        packs.add(await Isolate.run(() => _readPack(entry.path)));
      } catch (e) {
        debugPrint('ArrangerLibrary: ${entry.path} left out ($e)');
      }
    }
    return packs..sort((a, b) => a.name.compareTo(b.name));
  }

  static StylePack _readPack(String folder) {
    final text = File(p.join(folder, _stylesFile)).readAsStringSync();
    final sounds = p.join(folder, _soundsFile);
    final hasSounds = File(sounds).existsSync();
    return StylePack(folder, [
      for (final (index, style) in (jsonDecode(text) as List).indexed)
        ArrangerStyle.fromJson(
          style as Map<String, dynamic>,
          id: '${p.basename(folder)}/$index',
          soundfont: hasSounds ? sounds : null,
        ),
    ]);
  }

  /// Brings in the file at [path], replacing what came from one of the same
  /// name. Throws a [StyleImportException] when it cannot be used.
  Future<StylePack> import(String path) async {
    final target = p.join((await _folder).path, _nameOf(path));
    return Isolate.run(() {
      _convert(path, target);
      return _readPack(target);
    });
  }

  /// Deletes [pack] from the device. The player's own file is not touched.
  Future<void> delete(StylePack pack) =>
      Directory(pack.folder).delete(recursive: true);

  /// The name of the file at [path], safe for a folder.
  static String _nameOf(String path) => p
      .basenameWithoutExtension(path)
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');

  /// Turns the file at [source] into the pack [target].
  static void _convert(String source, String target) {
    // Beside its place first, so that a failure leaves no half of a pack.
    final work = Directory('$target.new');
    if (work.existsSync()) work.deleteSync(recursive: true);
    work.createSync(recursive: true);
    final file = File(source).openSync();
    try {
      final imported = _read(file, _nameOf(source));
      if (imported.styles.isEmpty) {
        throw const StyleImportException(StyleImportProblem.noStyles);
      }
      if (imported.presets.isNotEmpty) {
        SoundfontWriter.write(
            File(p.join(work.path, _soundsFile)), imported.presets);
      }
      File(p.join(work.path, _stylesFile)).writeAsStringSync(
          jsonEncode([for (final style in imported.styles) style.toJson()]));
      final place = Directory(target);
      if (place.existsSync()) place.deleteSync(recursive: true);
      work.renameSync(target);
    } on RangeError {
      // A file cut short, or one that only looks like what it is not.
      throw const StyleImportException(StyleImportProblem.unknownFile);
    } finally {
      file.closeSync();
      if (work.existsSync()) work.deleteSync(recursive: true);
    }
  }

  /// Reads [file] by what it holds, whatever its name ends in.
  static ImportedStyles _read(RandomAccessFile file, String name) {
    final head = file.readSync(32);
    if (OrgSetReader.recognises(head)) return OrgSetReader.read(file);
    if (YamahaStyleReader.recognises(head)) {
      file.setPositionSync(0);
      return YamahaStyleReader.read(
          Uint8List.fromList(file.readSync(file.lengthSync())), name);
    }
    final extension = p.extension(file.path).toLowerCase();
    throw StyleImportException(
      const {'.ppf', '.ppi', '.cpf', '.cpi', '.tyi', '.yep'}.contains(extension)
          ? StyleImportProblem.pack
          : StyleImportProblem.unknownFile,
    );
  }
}
