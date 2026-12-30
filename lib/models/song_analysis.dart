/// What was found by listening to a song: where its beats fall, which chord
/// sounds on each, and its key.
library;

/// How much of a chord is shown.
enum ChordLevel {
  /// Major or minor, and nothing else.
  basic,

  /// With sevenths, suspensions and the like.
  intermediate,

  /// With the bass too, where it is not the root: A/C#.
  advanced,
}

/// How a chord is built, with what its symbol adds to the root.
enum ChordQuality {
  major('', [0, 4, 7]),
  minor('m', [0, 3, 7]),
  seventh('7', [0, 4, 7, 10]),
  minorSeventh('m7', [0, 3, 7, 10]),
  majorSeventh('maj7', [0, 4, 7, 11]),
  diminished('dim', [0, 3, 6]),
  augmented('aug', [0, 4, 8]),
  suspendedSecond('sus2', [0, 2, 7]),
  suspendedFourth('sus4', [0, 5, 7]);

  const ChordQuality(this.suffix, this.intervals);

  final String suffix;

  /// Semitones above the root.
  final List<int> intervals;

  /// The plain chord a beginner plays in its place.
  ChordQuality get basic => intervals.contains(3) ? minor : major;
}

/// A key: its tonic, 0 for C, and whether it is minor.
class SongKey {
  /// Creates a key.
  const SongKey(this.tonic, {required this.isMinor});

  final int tonic;
  final bool isMinor;

  // Plain signs: the font of many phones lacks ♯, and borrows one that sits
  // too low.
  static const List<String> _sharps = [
    'C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B', //
  ];
  static const List<String> _flats = [
    'C', 'Db', 'D', 'Eb', 'E', 'F', 'Gb', 'G', 'Ab', 'A', 'Bb', 'B', //
  ];

  /// The black keys in the order in which key signatures sharpen them.
  static const List<int> _sharpOrder = [6, 1, 8, 3, 10];

  /// This key [semitones] higher.
  SongKey transposed(int semitones) =>
      SongKey((tonic + semitones) % 12, isMinor: isMinor);

  /// Its name, as "F#m".
  String get name => '${noteName(tonic)}${isMinor ? 'm' : ''}';

  /// How far round the circle of fifths the signature is: 1 for one sharp, −1
  /// for one flat.
  int get _fifths {
    final fifths = (tonic + (isMinor ? 3 : 0)) * 7 % 12;
    return fifths > 6 ? fifths - 12 : fifths;
  }

  /// How a musician spells the note [pitchClass] in this key: the third chord
  /// of E is G#m, and never Abm.
  String noteName(int pitchClass) {
    final order = _sharpOrder.indexOf(pitchClass);
    // The signature's sharps, and the one that comes next: the fourth raised.
    // In a minor key two more, those of its rising melodic scale.
    final isSharp = order <= _fifths + (isMinor ? 2 : 0);
    return (isSharp ? _sharps : _flats)[pitchClass];
  }
}

/// A chord: its root, 0 for C, how it is built, and its lowest note.
class SongChord {
  /// Creates a chord, over its root unless there is another [bass].
  const SongChord(this.root, this.quality, {int? bass}) : bass = bass ?? root;

  final int root;
  final ChordQuality quality;
  final int bass;

  /// This chord as shown at [level].
  SongChord at(ChordLevel level) => switch (level) {
        ChordLevel.basic => SongChord(root, quality.basic),
        ChordLevel.intermediate => SongChord(root, quality),
        ChordLevel.advanced => this,
      };

  /// Its symbol, spelled as in [key], both [semitones] higher.
  String nameIn(SongKey key, {int semitones = 0}) {
    final played = key.transposed(semitones);
    String note(int pitchClass) =>
        played.noteName((pitchClass + semitones) % 12);
    final over = bass == root ? '' : '/${note(bass)}';
    return '${note(root)}${quality.suffix}$over';
  }

  @override
  bool operator ==(Object other) =>
      other is SongChord &&
      other.root == root &&
      other.quality == quality &&
      other.bass == bass;

  @override
  int get hashCode => Object.hash(root, quality, bass);
}

/// One beat of a song.
class SongBeat {
  /// Creates a beat.
  const SongBeat(this.start, {this.isBarStart = false, this.chord});

  /// When it falls, in the song as recorded.
  final Duration start;

  /// Whether it is the first of a bar.
  final bool isBarStart;

  /// What sounds from it on, or null when nothing does but the rhythm.
  final SongChord? chord;
}

/// All that was found in a song.
class SongAnalysis {
  /// Creates an analysis; [beats] are in order.
  const SongAnalysis({required this.beats, required this.key, this.tempo});

  /// Reads an analysis back from storage.
  factory SongAnalysis.fromJson(Map<String, dynamic> json) => SongAnalysis(
        key: SongKey(json['tonic'] as int, isMinor: json['minor'] as bool),
        tempo: (json['tempo'] as num?)?.toDouble(),
        beats: [
          for (final beat in json['beats'] as List) _beatFrom(beat as List),
        ],
      );

  /// The layout of [toJson]. Raised when songs should be listened to again.
  static const int version = 2;

  final List<SongBeat> beats;
  final SongKey key;

  /// Beats a minute as recorded, or null when it has no steady beat.
  final double? tempo;

  /// The beat sounding at [position], or −1 before the first.
  int indexAt(Duration position) {
    var low = 0;
    var high = beats.length;
    // Halves the part where the first beat after [position] can be.
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (beats[middle].start <= position) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low - 1;
  }

  /// The chord shown at [level] on the beat [index], or null for none.
  SongChord? chordAt(int index, ChordLevel level) =>
      index < 0 ? null : beats.elementAtOrNull(index)?.chord?.at(level);

  /// Whether another chord begins on the beat [index], as shown at [level].
  bool isChange(int index, ChordLevel level) =>
      chordAt(index, level) != chordAt(index - 1, level);

  /// Index of the first beat after [index] with another chord than there, or
  /// −1 when none follows.
  int nextChange(int index, ChordLevel level) {
    for (var i = index + 1; i < beats.length; i++) {
      if (chordAt(i, level) != null && isChange(i, level)) return i;
    }
    return -1;
  }

  /// The analysis as stored: a beat is its milliseconds, 1 at the start of a
  /// bar or else 0, then the root, quality and bass of its chord if it
  /// has one.
  Map<String, dynamic> toJson() => {
        'version': version,
        'tonic': key.tonic,
        'minor': key.isMinor,
        if (tempo != null) 'tempo': tempo,
        'beats': [
          for (final beat in beats)
            [
              beat.start.inMilliseconds,
              beat.isBarStart ? 1 : 0,
              if (beat.chord case final chord?) ...[
                chord.root,
                chord.quality.name,
                chord.bass,
              ],
            ],
        ],
      };

  static SongBeat _beatFrom(List<dynamic> json) => SongBeat(
        Duration(milliseconds: json[0] as int),
        isBarStart: json[1] == 1,
        chord: json.length < 5
            ? null
            : SongChord(
                json[2] as int,
                ChordQuality.values.byName(json[3] as String),
                bass: json[4] as int,
              ),
      );
}
