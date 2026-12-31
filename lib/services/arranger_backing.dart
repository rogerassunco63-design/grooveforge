/// What the bass and the accompaniment play over a rhythm, as grids that
/// divide the bar evenly.
///
/// Bass and picking: a digit is a degree of the chord (`1` the root, `3`,
/// `5`, `7`, `8` the octave, `6` the sixth, `v` the fifth below). Chords and
/// pad: `X`, `x` and `o` strike it loud, medium and soft. In all of them `-`
/// holds the note before and `.` is silence.
class ArrangerBacking {
  /// Creates a backing. Each list goes from variation A to D; one that is
  /// shorter keeps its last grid.
  const ArrangerBacking({
    required this.tempo,
    required this.bass,
    this.chords = const [],
    this.picking = const [],
    this.pad = const [],
    this.bassProgram = 33,
    this.chordProgram = 24,
    this.pickingProgram = 24,
    this.padProgram = 48,
  });

  /// Quarter notes per minute the style is made for.
  final double tempo;

  final List<String> bass;
  final List<String> chords;
  final List<String> picking;
  final List<String> pad;

  /// General MIDI programs, from 0.
  final int bassProgram;
  final int chordProgram;
  final int pickingProgram;
  final int padProgram;

  /// The grid of [grids] for variation [index], or an empty one.
  static String gridOf(List<String> grids, int index) =>
      grids.isEmpty ? '' : grids[index < grids.length ? index : grids.length - 1];

  /// The backing of the rhythm [id], or a plain one that suits any meter.
  static ArrangerBacking of(String id) => _backings[id] ?? _plain;

  /// The rhythms that have a backing of their own, the best ones to offer
  /// first.
  static List<String> get ids => _backings.keys.toList();
}

/// A held root and a held chord, which fit a bar of any length.
const _plain = ArrangerBacking(
  tempo: 100,
  bass: ['1---'],
  chords: ['x---'],
  pad: ['', '', 'o---'],
  chordProgram: 4,
);

// General MIDI programs used below.
const _nylon = 24;
const _steel = 25;
const _clean = 27;
const _accordion = 21;
const _piano = 0;
const _electricPiano = 4;
const _organ = 16;
const _strings = 48;
const _warmPad = 89;
const _brass = 61;
const _acousticBass = 32;
const _slapBass = 36;

const Map<String, ArrangerBacking> _backings = {
  'forro': ArrangerBacking(
    tempo: 100,
    bass: [
      '1--5----1--5----',
      '1--5--8-1--5--v-',
      '1--5--8-1--5--v-',
      '1--1--5-8--5--v-',
    ],
    chords: ['..x...x...x...x.', '..x..xx...x..xx.'],
    picking: ['', '', '8.5.3.5.8.5.3.5.', '8.538.5.8.538.5.'],
    chordProgram: _accordion,
    pickingProgram: _steel,
  ),
  'baiao': ArrangerBacking(
    tempo: 95,
    bass: ['1--1----5--5----', '1--1--5-1--1--v-'],
    chords: ['..x...x...x...x.', 'x..x..x.x..x..x.'],
    picking: ['', '', '1.3.5.7.8.7.5.3.'],
    chordProgram: _accordion,
    pickingProgram: _steel,
  ),
  'xote': ArrangerBacking(
    tempo: 76,
    bass: ['1-----5-1-----5-', '1-----5-8-----v-', '1-----5-8--5--v-'],
    chords: ['..x...x...x...x.', '..x-..x-..x-..x-'],
    picking: ['', '', '', '8.5.3.5.8.5.3.5.'],
    chordProgram: _accordion,
    pickingProgram: _nylon,
  ),
  'piseiro': ArrangerBacking(
    tempo: 84,
    bass: ['1--1--1-1--1--1-', '1--1--5-1--1--v-', '1--1--8-1--5--v-'],
    chords: ['', '...x..x....x..x.', '..x..xx...x..xx.'],
    picking: ['8..5..3.8..5..3.', '8..5..3.8..7..5.'],
    chordProgram: _accordion,
    pickingProgram: _electricPiano,
    bassProgram: 38,
  ),
  'arrocha': ArrangerBacking(
    tempo: 74,
    bass: ['1-----5-1-----5-', '1-----5-8-----5-', '1--1--5-8--8--5-'],
    chords: ['x-----x-x-----x-', '..x-x-x-..x-x-x-'],
    picking: ['', '', '1.5.8.5.3.5.8.5.'],
    pad: ['o---------------'],
    chordProgram: _nylon,
    pickingProgram: _electricPiano,
    padProgram: _strings,
  ),
  'seresta': ArrangerBacking(
    tempo: 78,
    bass: ['1-------5---8---', '1-------5---v---'],
    chords: ['..x-x-x-..x-x-x-'],
    picking: ['', '', '1.5.8.5.3.5.8.5.'],
    pad: ['', 'o---------------'],
    chordProgram: _nylon,
    pickingProgram: _nylon,
    bassProgram: _acousticBass,
  ),
  'sertanejo': ArrangerBacking(
    tempo: 82,
    bass: ['1-------1-------', '1------11-----5-', '1--1----5-5-----'],
    chords: ['x---x-x---x-x-x-', 'x-x-x-xx..x-x-x-'],
    picking: ['1.5.8.5.3.5.8.5.', '', '8.5.3.5.8.5.3.5.'],
    pad: ['', 'o---------------'],
    chordProgram: _steel,
    pickingProgram: _steel,
  ),
  'vaneira': ArrangerBacking(
    tempo: 106,
    bass: ['1--5----1--5----', '1--5--8-1--5--v-'],
    chords: ['..x...x...x...x.', '..x.x.x...x.x.x.'],
    picking: ['', '', '8.5.3.5.8.5.3.5.'],
    chordProgram: _accordion,
    pickingProgram: _steel,
  ),
  'worship': ArrangerBacking(
    tempo: 70,
    bass: ['1---------------', '1-------1-1-----', '1-----1-1-1-5---'],
    chords: ['x-------x-------', 'x---x---x---x---', 'x---x---x-x-x---'],
    picking: ['', '', '8.5.8.5.8.5.8.5.'],
    pad: ['o---------------', 'x---------------'],
    chordProgram: _piano,
    pickingProgram: _clean,
    padProgram: _warmPad,
  ),
  'corinho': ArrangerBacking(
    tempo: 138,
    bass: ['1---5---1---5---', '1---5---8---v---', '1-3-5-6-8-6-5-3-'],
    chords: ['..x...x...x...x.'],
    picking: ['', '', '', '8.5.3.5.8.5.3.5.'],
    pad: ['', '', 'o---------------'],
    chordProgram: _accordion,
    pickingProgram: _steel,
    padProgram: _organ,
  ),
  'samba_groove': ArrangerBacking(
    tempo: 96,
    bass: ['1------15------5', '1------15---v--1'],
    chords: ['.x..x.x.x..x..x.', 'x.x..x.x.x.x..x.'],
    chordProgram: _nylon,
  ),
  'latin_bossa_nova': ArrangerBacking(
    tempo: 120,
    bass: ['1-----5-5-----1-'],
    chords: ['x--x--x---x--x--', 'x--x--x---x-x---'],
    pad: ['', '', 'o---------------'],
    chordProgram: _nylon,
    bassProgram: _acousticBass,
  ),
  'latin_cha_cha': ArrangerBacking(
    tempo: 120,
    bass: ['1-----5-8---5---'],
    chords: ['....x.......x...', '..x...x...x...x.'],
    chordProgram: _piano,
  ),
  'latin_salsa': ArrangerBacking(
    tempo: 180,
    bass: ['1-----5-----8---', '......5-----1---'],
    chords: ['x..x..x.x..x..x.'],
    pad: ['', '', 'o---------------'],
    chordProgram: _piano,
    padProgram: _brass,
    bassProgram: _acousticBass,
  ),
  'rock_basic': ArrangerBacking(
    tempo: 110,
    bass: ['1-1-1-1-1-1-1-1-', '1-1-1-1-5-5-1-1-'],
    chords: ['x-------x-------', 'x-x-x-x-x-x-x-x-'],
    pad: ['', '', 'o---------------'],
    chordProgram: _clean,
    padProgram: _organ,
    bassProgram: 34,
  ),
  'disco': ArrangerBacking(
    tempo: 118,
    bass: ['1-8-1-8-1-8-1-8-'],
    chords: ['..x...x...x...x.', '..xx..xx..xx..xx'],
    pad: ['', 'o---------------'],
    chordProgram: _clean,
  ),
  'funk_tight': ArrangerBacking(
    tempo: 100,
    bass: ['1..1..8.1...7.8.', '1..1..8.1.5.7.8.'],
    chords: ['..x..x....x..x..', '.xx..xx..xx..xx.'],
    chordProgram: _clean,
    bassProgram: _slapBass,
  ),
  'rnb': ArrangerBacking(
    tempo: 78,
    bass: ['1------11-------', '1-----111---5---'],
    chords: ['x-------x-------', 'x-----x---x-----'],
    pad: ['', 'o---------------'],
    chordProgram: _electricPiano,
  ),
  'country': ArrangerBacking(
    tempo: 110,
    bass: ['1-------5-------', '1-------v-------', '1-------5---6---'],
    chords: ['....x.......x...', '....x.x.....x.x.'],
    picking: ['', '1.5.8.5.3.5.8.5.'],
    chordProgram: _steel,
    pickingProgram: _steel,
    bassProgram: _acousticBass,
  ),
};
