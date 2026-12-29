import 'grooveforge_keyboard_plugin.dart';
import 'keyboard_mix.dart';

/// One part as a scene remembers it: which sound, and how it is mixed.
class ScenePart {
  /// Creates a part; see [ScenePart.of] to take one from the mixer.
  const ScenePart({
    required this.soundfontPath,
    required this.bank,
    required this.program,
    required this.mix,
    this.customName,
  });

  /// Takes down what [keyboard] sounds like now.
  factory ScenePart.of(GrooveForgeKeyboardPlugin keyboard) => ScenePart(
        soundfontPath: keyboard.soundfontPath,
        bank: keyboard.bank,
        program: keyboard.program,
        mix: keyboard.mix,
        customName: keyboard.customName,
      );

  /// Reads a part back from storage.
  factory ScenePart.fromJson(Map<String, dynamic> json) => ScenePart(
        soundfontPath: json['soundfont'] as String?,
        bank: (json['bank'] as num?)?.toInt() ?? 0,
        program: (json['program'] as num?)?.toInt() ?? 0,
        mix: KeyboardMix.fromJson(
          json['mix'] as Map<String, dynamic>? ?? const {},
        ),
        customName: json['name'] as String?,
      );

  final String? soundfontPath;
  final int bank;
  final int program;
  final KeyboardMix mix;

  /// The name the player gave the keyboard, if any.
  final String? customName;

  /// The part as stored.
  Map<String, dynamic> toJson() => {
        'soundfont': soundfontPath,
        'bank': bank,
        'program': program,
        'mix': mix.toJson(),
        if (customName != null) 'name': customName,
      };
}

/// A whole mixer under one name ("Piano + Pad"), called back with one touch.
class MixerScene {
  /// Creates a scene.
  const MixerScene({required this.name, required this.parts});

  /// Reads a scene back from storage.
  factory MixerScene.fromJson(Map<String, dynamic> json) => MixerScene(
        name: json['name'] as String? ?? '',
        parts: [
          for (final part in json['parts'] as List<dynamic>? ?? const [])
            ScenePart.fromJson(part as Map<String, dynamic>),
        ],
      );

  final String name;
  final List<ScenePart> parts;

  /// The scene as stored.
  Map<String, dynamic> toJson() => {
        'name': name,
        'parts': [for (final part in parts) part.toJson()],
      };
}
