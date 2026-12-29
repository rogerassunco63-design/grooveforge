import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mixer_scene.dart';

/// The player's scenes, each in a numbered place that never moves: on stage
/// the hand goes to the place, not to the name.
///
/// They belong to the app rather than to a project, so they are at hand
/// whatever the rack holds.
class MixerScenes extends ChangeNotifier {
  MixerScenes._();

  /// The app's own instance.
  static final MixerScenes instance = MixerScenes._();

  static const String _key = 'mixer_scenes';

  /// Places on one page, and pages.
  static const int pageSize = 16;
  static const int pageCount = 8;

  final Map<int, MixerScene> _scenes = {};
  int? _current;

  /// The place last called or saved, or null.
  int? get current => _current;

  /// The scene in [place] (from 0), or null when it is free.
  MixerScene? operator [](int place) => _scenes[place];

  /// Reads the saved scenes. One that cannot be read is left out rather than
  /// taking the others with it.
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _scenes.clear();
    final stored = jsonDecode(prefs.getString(_key) ?? '{}');
    for (final MapEntry(:key, :value) in (stored as Map).entries) {
      try {
        _scenes[int.parse(key as String)] =
            MixerScene.fromJson(value as Map<String, dynamic>);
      } catch (error) {
        debugPrint('MixerScenes: skipping scene $key: $error');
      }
    }
    notifyListeners();
  }

  /// Marks [place] as the one now playing.
  void select(int place) {
    _current = place;
    notifyListeners();
  }

  /// Keeps [scene] in [place], over whatever was there.
  Future<void> put(int place, MixerScene scene) {
    _scenes[place] = scene;
    return _save();
  }

  /// Frees [place].
  Future<void> remove(int place) {
    _scenes.remove(place);
    if (_current == place) _current = null;
    return _save();
  }

  /// Writes every scene to the device.
  Future<void> _save() async {
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        for (final MapEntry(:key, :value) in _scenes.entries)
          '$key': value.toJson(),
      }),
    );
  }
}
