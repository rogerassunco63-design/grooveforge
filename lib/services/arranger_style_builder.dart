import '../models/arranger_style.dart';
import '../models/drum_pattern_data.dart';
import 'arranger_backing.dart';
import 'drum_generator_engine.dart';
import 'drum_pattern_parser.dart';

/// Makes an [ArrangerStyle] of a drum rhythm: its grooves become the
/// variations A to D, its fills and ending the buttons of the same name, and
/// an [ArrangerBacking] adds the bass and the accompaniment.
class ArrangerStyleBuilder {
  ArrangerStyleBuilder._(this._pattern, this._backing);

  final DrumPatternData _pattern;
  final ArrangerBacking _backing;

  /// Builds the style of [pattern].
  static ArrangerStyle build(DrumPatternData pattern) =>
      ArrangerStyleBuilder._(pattern, ArrangerBacking.of(pattern.id))._build();

  /// Length of a bar.
  int get _bar => (_pattern.barBeats * kArrangerPpq).round();

  ArrangerStyle _build() => ArrangerStyle(
        id: _pattern.id,
        name: _pattern.name,
        beats: _pattern.timeSigNumerator,
        beatUnit: _pattern.timeSigDenominator,
        tempo: _backing.tempo,
        // In the order of [ArrangerPart]: a note's voice is its part's index.
        voices: [
          ArrangerVoice(
            part: ArrangerPart.drums,
            sound: (bank: 128, program: _pattern.kit.program),
          ),
          for (final (part, program) in [
            (ArrangerPart.bass, _backing.bassProgram),
            (ArrangerPart.chords, _backing.chordProgram),
            (ArrangerPart.picking, _backing.pickingProgram),
            (ArrangerPart.pad, _backing.padProgram),
          ])
            ArrangerVoice(part: part, sound: (bank: 0, program: program)),
        ],
        sections: {
          for (var i = 0; i < ArrangerSection.introCount; i++)
            ArrangerSection.intro + i: _intro(i),
          for (var i = 0; i < ArrangerSection.mainCount; i++) ...{
            ArrangerSection.main + i: _main(i),
            ArrangerSection.fill + i: _fill(i),
          },
          ArrangerSection.breakBar: _break(),
          for (var i = 0; i < ArrangerSection.endingCount; i++)
            ArrangerSection.ending + i: _ending(i),
        },
      );

  // ─── Sections ─────────────────────────────────────────────────────────────

  /// Intro I counts one bar with the sticks, II plays one bar of the groove
  /// and a fill, III three bars with the whole band and a fill.
  ArrangerSectionNotes _intro(int index) {
    if (index == 0) return ArrangerSectionNotes(1, _countIn());
    final grooveBars = index == 1 ? 1 : 3;
    return ArrangerSectionNotes(grooveBars + 1, [
      for (var bar = 0; bar < grooveBars; bar++) ...[
        ..._drums(_grooveBar(index - 1, bar), bar),
        if (index == 2) ..._band(1, bar),
      ],
      ..._drums(_fillBar(index), grooveBars),
      ..._firstChord(grooveBars),
    ]);
  }

  /// Variation [index]: its groove, as many bars as it has.
  ArrangerSectionNotes _main(int index) {
    final bars = _groove(index)?.bars ?? 1;
    return ArrangerSectionNotes(bars, [
      for (var bar = 0; bar < bars; bar++) ...[
        ..._drums(_grooveBar(index, bar), bar),
        ..._band(index, bar),
      ],
    ]);
  }

  /// The fill into variation [index], over the band of that variation.
  ArrangerSectionNotes _fill(int index) => ArrangerSectionNotes(
      1, [..._drums(_fillBar(index), 0), ..._band(index, 0)]);

  /// The break: everybody on the first beat, then silence, and the last beat
  /// of a fill to come back.
  ArrangerSectionNotes _break() {
    final comeback = _bar - _bar ~/ _pattern.timeSigNumerator;
    return ArrangerSectionNotes(1, [
      ..._hit(0),
      ..._drums(_fillBar(3), 0).where((note) => note.tick >= comeback),
    ]);
  }

  /// Ending I is one hit, II the ending of the rhythm, III a bar of fill
  /// before it.
  ArrangerSectionNotes _ending(int index) {
    if (index == 0) return ArrangerSectionNotes(1, [..._hit(0), ..._lastChord(0)]);
    final before = index == 2 ? 1 : 0;
    final written =
        _pattern.sections['ending']?.variations.firstOrNull?.barSequence ?? [];
    final last = before + (written.isEmpty ? 0 : written.length - 1);
    return ArrangerSectionNotes(last + 1, [
      if (before == 1) ...[..._drums(_fillBar(2), 0), ..._band(2, 0)],
      for (final (i, grid) in written.indexed) ..._drums(grid, before + i),
      if (written.isEmpty) ..._hit(last),
      for (var bar = before; bar < last; bar++) ..._band(1, bar),
      ..._lastChord(last),
    ]);
  }

  // ─── Drums ────────────────────────────────────────────────────────────────

  /// The grooves from the barest to the fullest, one per variation.
  late final List<DrumVariation> _grooves = [
    ...?_pattern.sections['groove']?.variations,
  ]..sort((a, b) => _density(a).compareTo(_density(b)));

  /// Hits per bar of [variation].
  static double _density(DrumVariation variation) =>
      variation.hitCount / variation.bars;

  /// The groove of variation [index]: the last one again when there are
  /// fewer than four.
  DrumVariation? _groove(int index) => _grooves.isEmpty
      ? null
      : _grooves[index < _grooves.length ? index : _grooves.length - 1];

  /// Bar [bar] of the groove of variation [index].
  DrumBarGrid? _grooveBar(int index, int bar) {
    final groove = _groove(index);
    return groove == null ? null : DrumGeneratorEngine.barOf(groove, bar);
  }

  /// The fill of rank [index], going round when there are fewer.
  DrumBarGrid? _fillBar(int index) {
    final fills = _pattern.sections['fill']?.variations ?? const [];
    if (fills.isEmpty) return _grooveBar(index, 0);
    final fill = fills[index % fills.length];
    // The last bar of a longer fill is the one that leads somewhere.
    return DrumGeneratorEngine.barOf(fill, fill.bars - 1);
  }

  /// Four sticks (or one per beat of the meter).
  List<ArrangerNote> _countIn() {
    final beat = _bar ~/ _pattern.timeSigNumerator;
    return [
      for (var i = 0; i < _pattern.timeSigNumerator; i++)
        _note(i * beat, beat ~/ 4, ArrangerPart.drums, 37, i == 0 ? 110 : 90),
    ];
  }

  /// The cymbal and the low drum together at the start of [bar].
  List<ArrangerNote> _hit(int bar) => [
        _note(bar * _bar, kArrangerPpq, ArrangerPart.drums, 49, 105),
        _note(bar * _bar, kArrangerPpq, ArrangerPart.drums, 36, 110),
        ..._firstChord(bar),
      ];

  /// The hits of [grids], played in [bar] of a section.
  List<ArrangerNote> _drums(DrumBarGrid? grids, int bar) => [
        if (grids != null)
          for (final MapEntry(:key, value: grid) in grids.entries)
            if (_pattern.instruments[key] case final drum?)
              for (var step = 0; step < grid.length; step++)
                if (DrumPatternParser.velocityScale(grid[step]) > 0)
                  _note(
                    bar * _bar + _swung(step * _bar ~/ grid.length, grids),
                    (drum.durationBeats * kArrangerPpq).round(),
                    ArrangerPart.drums,
                    drum.note,
                    (drum.baseVelocity *
                            DrumPatternParser.velocityScale(grid[step]))
                        .round(),
                  ),
      ];

  /// Where a hit written at [tick] of the bar falls with the swing of the
  /// rhythm: the middle of each pair of notes moves later, and what is around
  /// it in proportion. A triplet grid already swings.
  int _swung(int tick, DrumBarGrid grids) {
    final ratio = _pattern.feel.defaultSwingRatio;
    if (ratio == 0.5 || grids.subdivision == DrumSubdivision.triplet) {
      return tick;
    }
    final pair = (_pattern.swingUnit.pairBeats * kArrangerPpq).round();
    final inPair = (tick % pair) / pair;
    final bent = inPair < 0.5
        ? inPair * 2 * ratio
        : ratio + (inPair - 0.5) * 2 * (1 - ratio);
    return tick - tick % pair + (bent * pair).round();
  }

  // ─── Bass and accompaniment ───────────────────────────────────────────────

  /// Bass keys by the degree written: C2 is the root.
  static const Map<String, int> _bassKeys = {
    'v': 31, '1': 36, '3': 40, '5': 43, '6': 45, '7': 47, '8': 48, //
  };

  /// Picked keys, two octaves above.
  static const Map<String, int> _pickedKeys = {
    'v': 55, '1': 60, '3': 64, '5': 67, '6': 69, '7': 71, '8': 72, //
  };

  /// The chord: root, third, fifth, and the seventh or the octave.
  static const List<int> _chordKeys = [60, 64, 67, 71];

  /// The chord spread lower, for the pad.
  static const List<int> _padKeys = [48, 55, 64, 71];

  /// Velocities of a chord by the letter written.
  static const Map<String, int> _strength = {'X': 96, 'x': 78, 'o': 58};

  /// Everything but the drums of variation [index], in [bar] of a section.
  List<ArrangerNote> _band(int index, int bar) => [
        ..._line(ArrangerPart.bass,
            ArrangerBacking.gridOf(_backing.bass, index), _bassKeys, 98, bar),
        ..._line(
            ArrangerPart.picking,
            ArrangerBacking.gridOf(_backing.picking, index),
            _pickedKeys,
            74,
            bar),
        ..._stabs(ArrangerPart.chords,
            ArrangerBacking.gridOf(_backing.chords, index), _chordKeys, bar),
        ..._stabs(ArrangerPart.pad,
            ArrangerBacking.gridOf(_backing.pad, index), _padKeys, bar),
      ];

  /// The single notes of [grid].
  List<ArrangerNote> _line(
    ArrangerPart part,
    String grid,
    Map<String, int> keys,
    int velocity,
    int bar,
  ) =>
      [
        for (var step = 0; step < grid.length; step++)
          if (keys[grid[step]] case final key?)
            _held(part, grid, step, key, velocity, bar),
      ];

  /// The chords of [grid], every one of [keys] at once.
  List<ArrangerNote> _stabs(
    ArrangerPart part,
    String grid,
    List<int> keys,
    int bar,
  ) =>
      [
        for (var step = 0; step < grid.length; step++)
          if (_strength[grid[step]] case final velocity?)
            for (final key in keys) _held(part, grid, step, key, velocity, bar),
      ];

  /// The note written at [step] of [grid], held as long as `-` follows.
  ArrangerNote _held(
    ArrangerPart part,
    String grid,
    int step,
    int key,
    int velocity,
    int bar,
  ) {
    var end = step + 1;
    while (end < grid.length && grid[end] == '-') {
      end++;
    }
    final start = step * _bar ~/ grid.length;
    // Let go a little early, so that the same note can be heard again.
    final length = end * _bar ~/ grid.length - start - _release;
    return _note(bar * _bar + start, length, part, key, velocity);
  }

  /// Silence left between two notes written one after the other.
  static const int _release = 12;

  /// The band on the first beat of [bar] only.
  List<ArrangerNote> _firstChord(int bar) => _struck(bar, kArrangerPpq ~/ 2);

  /// The last chord of the song, held through [bar].
  List<ArrangerNote> _lastChord(int bar) => _struck(bar, _bar - _release);

  /// The root and the chord together at the start of [bar].
  List<ArrangerNote> _struck(int bar, int length) => [
        _note(bar * _bar, length, ArrangerPart.bass, 36, 104),
        for (final key in _chordKeys)
          _note(bar * _bar, length, ArrangerPart.chords, key, 88),
      ];

  ArrangerNote _note(
    int tick,
    int length,
    ArrangerPart part,
    int key,
    int velocity,
  ) =>
      ArrangerNote(
        tick: tick,
        length: length < 1 ? 1 : length,
        voice: part.index,
        key: key,
        velocity: velocity.clamp(1, 127),
      );
}
