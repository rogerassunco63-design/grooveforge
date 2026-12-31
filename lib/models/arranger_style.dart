/// Ticks in a quarter note, as `native_audio/gf_arranger.h` counts them.
const int kArrangerPpq = 480;

/// What a style plays, each with its own level in the arranger.
enum ArrangerPart {
  drums,

  /// The bass, which takes the lower note of a slash chord.
  bass,

  /// The instrument that strums or stabs the chord.
  chords,

  /// A second one, which picks the notes of the chord one by one.
  picking,

  /// A sound held under the others.
  pad,

  /// A second kit, in imported styles.
  percussion,

  /// More accompaniment, in imported styles.
  extra,
  extra2;

  /// Whether its keys are drums, which never follow the chord.
  bool get isKit => this == drums || this == percussion;
}

/// The stretches of a style, numbered as in `native_audio/gf_arranger.h`.
///
/// Three intros, the four variations, a fill leading into each, a break and
/// three endings.
abstract final class ArrangerSection {
  static const int intro = 0;
  static const int introCount = 3;
  static const int main = 3;
  static const int mainCount = 4;
  static const int fill = 7;
  static const int breakBar = 11;
  static const int ending = 12;
  static const int endingCount = 3;

  /// Whether [section] is one of the variations.
  static bool isMain(int section) => section >= main && section < fill;

  /// Whether [section] is a fill or the break.
  static bool isFill(int section) => section >= fill && section <= breakBar;
}

/// A sound of the band: a bank and program of its soundfont.
typedef BandSound = ({int bank, int program});

/// One sound a part plays with. A part has several when its instrument
/// changes from one section to another. Each takes a MIDI channel.
class ArrangerVoice {
  /// Creates a voice of [part].
  const ArrangerVoice({
    required this.part,
    required this.sound,
    this.volume = 127,
    this.pan = 64,
  });

  /// Reads a voice written by [toJson].
  factory ArrangerVoice.fromJson(List<dynamic> json) => ArrangerVoice(
        part: ArrangerPart.values.byName(json[0] as String),
        sound: (bank: json[1] as int, program: json[2] as int),
        volume: json[3] as int,
        pan: json[4] as int,
      );

  final ArrangerPart part;
  final BandSound sound;

  /// Its level and stereo place in the style, each from 0 to 127.
  final int volume;
  final int pan;

  List<Object> toJson() =>
      [part.name, sound.bank, sound.program, volume, pan];
}

/// One note of a section, written as if the chord were C major seventh.
class ArrangerNote {
  /// Creates a note starting at [tick] and held for [length] ticks.
  const ArrangerNote({
    required this.tick,
    required this.length,
    required this.voice,
    required this.key,
    required this.velocity,
  });

  final int tick;
  final int length;

  /// Index of its [ArrangerVoice] in the style.
  final int voice;
  final int key;
  final int velocity;
}

/// One section of a style: [bars] bars of [notes], in order of time.
class ArrangerSectionNotes {
  /// Creates a section, sorting [notes].
  ArrangerSectionNotes(this.bars, List<ArrangerNote> notes)
      : notes = [...notes]..sort((a, b) => a.tick.compareTo(b.tick));

  /// Reads a section written by [toJson].
  factory ArrangerSectionNotes.fromJson(List<dynamic> json) {
    final all = (json[1] as List).cast<int>();
    return ArrangerSectionNotes(json[0] as int, [
      for (var i = 0; i + 4 < all.length; i += 5)
        ArrangerNote(
          tick: all[i],
          length: all[i + 1],
          voice: all[i + 2],
          key: all[i + 3],
          velocity: all[i + 4],
        ),
    ]);
  }

  final int bars;
  final List<ArrangerNote> notes;

  /// The notes as one row of numbers: a style has thousands.
  List<Object> toJson() => [
        bars,
        [
          for (final n in notes) ...[
            n.tick, n.length, n.voice, n.key, n.velocity, //
          ],
        ],
      ];
}

/// A rhythm with its accompaniment, ready for the native engine.
class ArrangerStyle {
  /// Creates a style.
  const ArrangerStyle({
    required this.id,
    required this.name,
    required this.beats,
    required this.beatUnit,
    required this.tempo,
    required this.voices,
    required this.sections,
    this.soundfont,
    this.partNames = const {},
    this.keyNames = const {},
    this.isImported = false,
  });

  /// Reads an imported style written by [toJson], which plays on [soundfont].
  factory ArrangerStyle.fromJson(
    Map<String, dynamic> json, {
    required String id,
    String? soundfont,
  }) =>
      ArrangerStyle(
        id: id,
        name: json['name'] as String,
        beats: json['beats'] as int,
        beatUnit: json['beatUnit'] as int,
        tempo: (json['tempo'] as num).toDouble(),
        voices: [
          for (final voice in json['voices'] as List)
            ArrangerVoice.fromJson(voice as List),
        ],
        sections: {
          for (final MapEntry(:key, :value) in (json['sections'] as Map).entries)
            int.parse(key as String):
                ArrangerSectionNotes.fromJson(value as List),
        },
        partNames: {
          for (final MapEntry(:key, :value) in (json['parts'] as Map).entries)
            ArrangerPart.values.byName(key as String): value as String,
        },
        keyNames: {
          for (final MapEntry(:key, :value)
              in (json['keys'] as Map? ?? const {}).entries)
            ArrangerPart.values.byName(key as String): {
              for (final name in (value as Map).entries)
                int.parse(name.key as String): name.value as String,
            },
        },
        soundfont: soundfont,
        isImported: true,
      );

  /// Most voices a style can have: one per MIDI channel.
  static const int maxVoices = 16;

  final String id;
  final String name;

  /// The time signature: [beats] of 1/[beatUnit].
  final int beats;
  final int beatUnit;

  /// Quarter notes per minute it is made for.
  final double tempo;

  /// The sounds, by the number its notes give them.
  final List<ArrangerVoice> voices;

  /// What each [ArrangerSection] plays. An imported style may lack some.
  final Map<int, ArrangerSectionNotes> sections;

  /// The soundfont its sounds are in, or null for the app's own.
  final String? soundfont;

  /// What the style's author called the sound of each part.
  final Map<ArrangerPart, String> partNames;

  /// And the recording on each key of its kits.
  final Map<ArrangerPart, Map<int, String>> keyNames;

  /// Whether the player brought it in from a file.
  final bool isImported;

  /// The parts it has, in order.
  List<ArrangerPart> get parts => [
        for (final part in ArrangerPart.values)
          if (voices.any((voice) => voice.part == part)) part,
      ];

  /// Length of a bar.
  int get barTicks => beats * 4 * kArrangerPpq ~/ beatUnit;

  /// Length of a beat, as the player counts it.
  int get beatTicks => 4 * kArrangerPpq ~/ beatUnit;

  Map<String, Object> toJson() => {
        'name': name,
        'beats': beats,
        'beatUnit': beatUnit,
        'tempo': tempo,
        'voices': [for (final voice in voices) voice.toJson()],
        'sections': {
          for (final MapEntry(:key, :value) in sections.entries)
            '$key': value.toJson(),
        },
        'parts': {
          for (final MapEntry(:key, :value) in partNames.entries)
            key.name: value,
        },
        'keys': {
          for (final MapEntry(:key, :value) in keyNames.entries)
            key.name: {
              for (final name in value.entries) '${name.key}': name.value,
            },
        },
      };
}
