/// Ticks in a quarter note, as `native_audio/gf_arranger.h` counts them.
const int kArrangerPpq = 480;

/// What a style plays, in the order of the native engine's parts.
enum ArrangerPart {
  /// The kit, whose keys never follow the chord.
  drums(9),

  /// The bass, which takes the lower note of a slash chord.
  bass(0),

  /// The instrument that strums or stabs the chord.
  chords(1),

  /// A second one, which picks the notes of the chord one by one.
  picking(2),

  /// A sound held under the others.
  pad(3);

  const ArrangerPart(this.channel);

  /// Its MIDI channel (0-based) on the band's own synth.
  final int channel;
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

/// One note of a section, written as if the chord were C major seventh.
class ArrangerNote {
  /// Creates a note starting at [tick] and held for [length] ticks.
  const ArrangerNote({
    required this.tick,
    required this.length,
    required this.part,
    required this.key,
    required this.velocity,
  });

  final int tick;
  final int length;
  final ArrangerPart part;
  final int key;
  final int velocity;

  /// Whether the engine moves it to the chord held.
  bool get followsChord => part != ArrangerPart.drums;
}

/// One section of a style: [bars] bars of [notes], in order of time.
class ArrangerSectionNotes {
  /// Creates a section, sorting [notes].
  ArrangerSectionNotes(this.bars, List<ArrangerNote> notes)
      : notes = [...notes]..sort((a, b) => a.tick.compareTo(b.tick));

  final int bars;
  final List<ArrangerNote> notes;
}

/// A sound of the band: a bank and program of the General MIDI soundfont.
typedef BandSound = ({int bank, int program});

/// A rhythm with its accompaniment, ready for the native engine.
class ArrangerStyle {
  /// Creates a style.
  const ArrangerStyle({
    required this.id,
    required this.name,
    required this.beats,
    required this.beatUnit,
    required this.tempo,
    required this.sounds,
    required this.sections,
  });

  final String id;
  final String name;

  /// The time signature: [beats] of 1/[beatUnit].
  final int beats;
  final int beatUnit;

  /// Quarter notes per minute it is made for.
  final double tempo;

  /// The sound of each part.
  final Map<ArrangerPart, BandSound> sounds;

  /// What each [ArrangerSection] plays.
  final Map<int, ArrangerSectionNotes> sections;

  /// Length of a bar.
  int get barTicks => beats * 4 * kArrangerPpq ~/ beatUnit;

  /// Length of a beat, as the player counts it.
  int get beatTicks => 4 * kArrangerPpq ~/ beatUnit;
}
