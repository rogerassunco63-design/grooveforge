import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Why an SFZ import failed.
enum SfzImportProblem {
  /// Nothing in the folder or .zip is an .sfz file.
  noSfz,

  /// The file chosen is not a .zip.
  notAZip,

  /// The device ran out of room.
  noSpace,

  /// Anything else: a file that cannot be read, usually.
  unreadable,
}

/// Thrown by [SfzLibrary.pick] when what was chosen could not be brought in.
class SfzImportException implements Exception {
  /// Creates the exception for [problem].
  const SfzImportException(this.problem);

  /// What went wrong.
  final SfzImportProblem problem;
}

/// A folder of SFZ instruments, seen as a soundfont: each .sfz file in it is a
/// preset, numbered in alphabetical order.
///
/// Everywhere else in the app a package is known by the path of its folder, as
/// a soundfont is by that of its .sf2 file, so mixers, scenes and projects
/// handle both alike.
class SfzPackage {
  SfzPackage._(this._files);

  /// Name of the folder packages live in, by which one is recognised.
  static const String folderName = 'sfz_packages';

  /// Presets in a bank, as in MIDI.
  static const int _bankSize = 128;

  /// Paths of the .sfz files, in preset order.
  final List<String> _files;

  /// Whether [path] is that of a package rather than of an .sf2 file.
  static bool isPackage(String? path) =>
      path != null && p.basename(p.dirname(path)) == folderName;

  /// Lists the instruments of the package at [path].
  static Future<SfzPackage> read(String path) async {
    final files = <String>[];
    await for (final entity in Directory(path).list(recursive: true)) {
      if (entity is! File) continue;
      if (p.extension(entity.path).toLowerCase() != '.sfz') continue;
      files.add(entity.path);
    }
    final parts = await _included(files);
    // One of several files that make up an instrument is not one by itself.
    // Should they all look that way, better show them than nothing.
    final whole = files.where((f) => !parts.contains(_key(f))).toList();
    return SfzPackage._((whole.isEmpty ? files : whole)..sort(_byName));
  }

  /// Alphabetical, without regard to capitals.
  static int _byName(String a, String b) =>
      a.toLowerCase().compareTo(b.toLowerCase());

  /// How file names are compared: SFZ files are often written on Windows,
  /// where capitals make no difference.
  static String _key(String path) => p.basename(path).toLowerCase();

  static final RegExp _include = RegExp(r'#include\s+"([^"]+)"');

  /// Names of the files that others among [files] include.
  static Future<Set<String>> _included(List<String> files) async {
    final names = <String>{};
    for (final file in files) {
      // Latin-1 reads any byte: only the ASCII parts matter here.
      final text = String.fromCharCodes(await File(file).readAsBytes());
      for (final match in _include.allMatches(text)) {
        names.add(_key(match[1]!.replaceAll('\\', '/')));
      }
    }
    return names;
  }

  /// Bank → program → name, like the presets of a soundfont.
  Map<int, Map<int, String>> get presets => {
        for (var i = 0; i < _files.length; i += _bankSize)
          i ~/ _bankSize: {
            for (var j = i; j < _files.length && j < i + _bankSize; j++)
              j - i: p.basenameWithoutExtension(_files[j]),
          },
      };

  /// The .sfz file of a preset, or null when there is none.
  String? fileOf({required int bank, required int program}) {
    final index = bank * _bankSize + program;
    return index >= 0 && index < _files.length ? _files[index] : null;
  }
}

/// Brings SFZ packages into the app's storage, through `SfzImportPlugin`.
abstract final class SfzLibrary {
  static const MethodChannel _channel =
      MethodChannel('com.grooveforge/sfz_import');

  /// Whether SFZ instruments can be played on this platform.
  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// Has the player choose a folder, or a .zip when [zip] is set, and copies
  /// it in, calling [onProgress] with the megabytes copied so far.
  ///
  /// Returns the package's path, or null when nothing was chosen. Throws an
  /// [SfzImportException] when it could not be brought in.
  static Future<String?> pick({
    required bool zip,
    required void Function(int megabytes) onProgress,
  }) async {
    final support = await getApplicationSupportDirectory();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') onProgress(call.arguments as int);
    });
    try {
      return await _channel.invokeMethod<String>(
        zip ? 'pickZip' : 'pickFolder',
        {'library': p.join(support.path, SfzPackage.folderName)},
      );
    } on PlatformException catch (e) {
      throw SfzImportException(switch (e.code) {
        'NO_SFZ' => SfzImportProblem.noSfz,
        'NOT_A_ZIP' => SfzImportProblem.notAZip,
        'NO_SPACE' => SfzImportProblem.noSpace,
        _ => SfzImportProblem.unreadable,
      });
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  /// Deletes the package at [path] from the device.
  static Future<void> delete(String path) async {
    final folder = Directory(path);
    if (SfzPackage.isPackage(path) && folder.existsSync()) {
      await folder.delete(recursive: true);
    }
  }
}
