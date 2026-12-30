import 'dart:convert';

import 'mixer_controls.dart';
import 'mixer_scenes.dart';

/// A copy of the player's scenes and hardware links in one file, kept outside
/// the app: uninstalling it erases everything it stored.
///
/// The soundfonts are not in the copy. A scene finds its sounds again once
/// files of the same name are imported.
abstract final class MixerBackup {
  /// Marks the file as one of ours.
  static const String _format = 'grooveforge-mixer';

  /// Name suggested for the file.
  static const String fileName = 'grooveforge-meus-sons.json';

  /// The copy, as the text of the file.
  static String encode(MixerScenes scenes, MixerControls controls) =>
      jsonEncode({
        'format': _format,
        'version': 1,
        'scenes': scenes.toJson(),
        'controls': controls.toJson(),
      });

  /// Brings back the copy [text] and returns how many scenes it held, or null
  /// when it is not a copy. Nothing already saved is lost.
  static Future<int?> restore(
    String text,
    MixerScenes scenes,
    MixerControls controls,
  ) async {
    final copy = _read(text);
    if (copy == null) return null;
    final stored = copy['scenes'];
    final links = copy['controls'];
    if (links is List) await controls.merge(links);
    return stored is Map<String, dynamic> ? scenes.merge(stored) : 0;
  }

  /// The contents of the file, or null if it is something else.
  static Map<String, dynamic>? _read(String text) {
    try {
      final copy = jsonDecode(text);
      if (copy is! Map<String, dynamic>) return null;
      return copy['format'] == _format ? copy : null;
    } on FormatException {
      return null;
    }
  }
}
