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

  /// Adds the scenes of a copy made with [toJson] and returns how many it
  /// holds. One whose place is taken by another scene goes to a free place.
  Future<int> merge(Map<String, dynamic> json) async {
    var count = 0;
    for (final MapEntry(:key, :value) in json.entries) {
      try {
        final scene = MixerScene.fromJson(value as Map<String, dynamic>);
        final place = _placeFor(int.parse(key), scene);
        if (place == null) continue;
        _scenes[place] = scene;
        count++;
      } catch (error) {
        debugPrint('MixerScenes: skipping scene $key: $error');
      }
    }
    await _save();
    return count;
  }

  /// Where to put [scene], which was in [place]: there if it is free or holds
  /// the same scene, else in the first free place, or null when all are taken.
  int? _placeFor(int place, MixerScene scene) {
    const placeCount = pageSize * pageCount;
    final isValid = place >= 0 && place < placeCount;
    final there = _scenes[place];
    final isFree = there == null ||
        jsonEncode(there.toJson()) == jsonEncode(scene.toJson());
    if (isValid && isFree) return place;
    for (var other = 0; other < placeCount; other++) {
      if (_scenes[other] == null) return other;
    }
    return null;
  }

  /// Every scene by its place, as stored.
  Map<String, dynamic> toJson() => {
        for (final MapEntry(:key, :value) in _scenes.entries)
          '$key': value.toJson(),
      };

  /// Writes every scene to the device.
  Future<void> _save() async {
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(toJson()));
  }
}
