import 'dart:math' show max, min;

/// One keyboard's settings in the mixer: its level and place in the stereo
/// field, which keys it answers, and whether it plays with the other parts.
///
/// Immutable, so the mixer can compare an old value with a new one. Levels
/// are kept in MIDI's own 0–127 steps: they are sent to the synth as control
/// changes, and a controller's knob sends the same numbers back.
class KeyboardMix {
  /// Creates a mix; every default is what a keyboard sounds like untouched.
  const KeyboardMix({
    this.volume = defaultVolume,
    this.pan = centrePan,
    this.muted = false,
    this.solo = false,
    this.layered = false,
    this.lowKey = 0,
    this.highKey = 127,
    this.transpose = 0,
    this.controller,
  });

  /// The General MIDI level of a channel nobody has touched.
  static const int defaultVolume = 100;

  /// The MIDI pan value of the middle of the stereo field.
  static const int centrePan = 64;

  /// Furthest transposition either way: two octaves, in semitones.
  static const int maxTranspose = 24;

  /// Level, 0 (silent) to 127, sent as control change 7.
  final int volume;

  /// Place in the stereo field, 0 (left) to 127 (right), control change 10.
  final int pan;

  /// Whether the part is silenced.
  final bool muted;

  /// Whether the part is heard alone, with the other solo parts.
  final bool solo;

  /// Whether the part also plays what the other layered parts receive.
  final bool layered;

  /// Lowest and highest MIDI keys the part answers, both included.
  final int lowKey;
  final int highKey;

  /// Semitones added to every key played.
  final int transpose;

  /// Name of the only MIDI controller that plays the part, or null when any
  /// does.
  final String? controller;

  /// Whether the part answers every key.
  bool get hasFullRange => lowKey == 0 && highKey == 127;

  /// The ends of a piano's 88 keys, A0 and C8. A part that reaches one of them
  /// answers everything beyond too, and shows no further.
  static const int pianoLowest = 21;
  static const int pianoHighest = 108;

  /// [lowKey] and [highKey] as shown to the player.
  int get shownLowKey => max(lowKey, pianoLowest);
  int get shownHighKey => min(highKey, pianoHighest);

  /// This mix answering from [key] up. Past the last key, that one gives way,
  /// as a part without keys would only seem broken.
  KeyboardMix withLowKey(int key) => copyWith(
        lowKey: key <= pianoLowest ? 0 : key,
        highKey: key > highKey ? 127 : highKey,
      );

  /// This mix answering up to [key]; before the first key, that one gives way.
  KeyboardMix withHighKey(int key) => copyWith(
        highKey: key >= pianoHighest ? 127 : key,
        lowKey: key < lowKey ? 0 : lowKey,
      );

  /// This mix with some values replaced, each kept within its limits. An
  /// empty [controller] means any.
  KeyboardMix copyWith({
    int? volume,
    int? pan,
    bool? muted,
    bool? solo,
    bool? layered,
    int? lowKey,
    int? highKey,
    int? transpose,
    String? controller,
  }) =>
      KeyboardMix(
        volume: _midi(volume ?? this.volume),
        pan: _midi(pan ?? this.pan),
        muted: muted ?? this.muted,
        solo: solo ?? this.solo,
        layered: layered ?? this.layered,
        lowKey: _midi(lowKey ?? this.lowKey),
        highKey: _midi(highKey ?? this.highKey),
        transpose: (transpose ?? this.transpose)
            .clamp(-maxTranspose, maxTranspose)
            .toInt(),
        controller: switch (controller) {
          null => this.controller,
          '' => null,
          _ => controller,
        },
      );

  /// The values that differ from the defaults, for the project file. An
  /// untouched keyboard adds nothing to it.
  Map<String, dynamic> toJson() => {
        if (volume != defaultVolume) 'volume': volume,
        if (pan != centrePan) 'pan': pan,
        if (muted) 'muted': true,
        if (solo) 'solo': true,
        if (layered) 'layered': true,
        if (lowKey != 0) 'lowKey': lowKey,
        if (highKey != 127) 'highKey': highKey,
        if (transpose != 0) 'transpose': transpose,
        if (controller != null) 'controller': controller,
      };

  /// Reads a mix back from a project file; what is missing or out of limits
  /// falls back to a playable value.
  factory KeyboardMix.fromJson(Map<String, dynamic> json) =>
      const KeyboardMix().copyWith(
        volume: (json['volume'] as num?)?.toInt(),
        pan: (json['pan'] as num?)?.toInt(),
        muted: json['muted'] == true,
        solo: json['solo'] == true,
        layered: json['layered'] == true,
        lowKey: (json['lowKey'] as num?)?.toInt(),
        highKey: (json['highKey'] as num?)?.toInt(),
        transpose: (json['transpose'] as num?)?.toInt(),
        controller: json['controller'] as String?,
      );

  /// Keeps [value] within MIDI's 0–127.
  static int _midi(int value) => value.clamp(0, 127).toInt();
}
