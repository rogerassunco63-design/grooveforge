import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the player chose about the mixer: whether the app starts in it, and
/// which way it is held on a phone.
///
/// One for the whole app, like the settings it keeps.
class MixerPreferences extends ChangeNotifier {
  MixerPreferences._();

  /// The app's own instance.
  static final MixerPreferences instance = MixerPreferences._();

  static const String _opensFirstKey = 'mixer_opens_first';
  static const String _landscapeKey = 'mixer_landscape';

  bool _opensFirst = true;
  bool _landscape = true;

  /// Whether the app starts in the mixer, over the rack.
  bool get opensFirst => _opensFirst;

  /// Whether the mixer lies on its side on a phone, rather than upright.
  bool get landscape => _landscape;

  /// Reads the saved choices; what was never chosen keeps its default.
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _opensFirst = prefs.getBool(_opensFirstKey) ?? true;
    _landscape = prefs.getBool(_landscapeKey) ?? true;
    notifyListeners();
  }

  /// Sets and saves whether the app starts in the mixer.
  Future<void> setOpensFirst(bool value) async {
    _opensFirst = value;
    notifyListeners();
    await _save(_opensFirstKey, value);
  }

  /// Sets and saves which way the mixer is held.
  Future<void> setLandscape(bool value) async {
    _landscape = value;
    notifyListeners();
    await _save(_landscapeKey, value);
  }

  /// Writes one choice to the device.
  static Future<void> _save(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }
}
