import 'chord_detector.dart';

/// The chord the left hand holds, as the arranger follows it.
class HeldChord {
  /// Creates a chord on [root], with [bass] as its lowest note (both pitch
  /// classes, 0 being C) and the [suffix] of a [ChordDetector] template.
  const HeldChord(this.root, this.suffix, {int? bass}) : bass = bass ?? root;

  final int root;
  final int bass;
  final String suffix;

  static const List<String> _names = [
    'C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B', //
  ];

  /// Its name, such as `Am7` or `D/F#`.
  String get name =>
      '${_names[root]}$suffix${bass == root ? '' : '/${_names[bass]}'}';

  /// The same chord [semitones] higher.
  HeldChord transposed(int semitones) => HeldChord(
        (root + semitones) % 12,
        suffix,
        bass: (bass + semitones) % 12,
      );

  /// The chord held with [keys], or null when they make none, in which case
  /// the player keeps the last one.
  ///
  /// Three keys or more are read as they are. Fewer are the shortcuts of the
  /// arranger keyboards: one key is its major chord, and a key above it says
  /// which other chord it is.
  static HeldChord? fromKeys(Set<int> keys) {
    if (keys.isEmpty) return null;
    final lowest = keys.reduce((a, b) => a < b ? a : b);
    if (keys.length == 1) return HeldChord(lowest % 12, '');
    if (keys.length == 2) {
      final highest = keys.reduce((a, b) => a > b ? a : b);
      return _fromTwo(lowest, highest - lowest);
    }
    final match = ChordDetector.identifyChord(keys);
    if (match == null) return null;
    return HeldChord(match.rootPc, match.suffix, bass: lowest % 12);
  }

  /// The chord of [root] with one more key [interval] semitones above.
  static HeldChord _fromTwo(int root, int interval) => switch (interval % 12) {
        3 => HeldChord(root % 12, 'm'),
        10 => HeldChord(root % 12, '7'),
        11 => HeldChord(root % 12, 'maj7'),
        // A fourth up is a fifth upside down: the upper key is the root.
        5 => HeldChord((root + 5) % 12, '', bass: root % 12),
        _ => HeldChord(root % 12, ''),
      };

  /// How far each step above the root moves so that notes written for a major
  /// seventh fit this chord: the `shape` of `gf_arranger_set_chord`.
  ///
  /// Only the third, fifth, sixth and seventh are ever written; the steps
  /// between them stay where they are.
  List<int> get shape {
    final minorThird = suffix.startsWith('m') && !suffix.startsWith('maj') ||
        suffix.startsWith('dim');
    final third = switch (suffix) {
      'sus2' => -2,
      'sus4' || '7sus4' => 1,
      // A bare fifth has no third: the note doubles the fifth's neighbour.
      '5' => 3,
      _ => minorThird ? -1 : 0,
    };
    final fifth = suffix.startsWith('dim') || suffix.endsWith('b5')
        ? -1
        : suffix == 'aug'
            ? 1
            : 0;
    final seventh = switch (suffix) {
      'maj7' || 'mMaj7' => 0,
      '6' || 'm6' || 'dim7' => -2,
      '7' || 'm7' || 'm7b5' || '7sus4' => -1,
      // No seventh in the chord: the octave of its root.
      _ => 1,
    };
    return [0, 0, 0, 0, third, 0, 0, fifth, 0, 0, 0, seventh];
  }

  @override
  bool operator ==(Object other) =>
      other is HeldChord &&
      other.root == root &&
      other.bass == bass &&
      other.suffix == suffix;

  @override
  int get hashCode => Object.hash(root, bass, suffix);
}
