import 'arranger_style.dart';

/// A drum of a style, with every key that plays it: the three strokes of a
/// triangle are one piece.
class DrumPiece {
  const DrumPiece._(this.part, this.name, this.gmKey, this.keys, this.voices);

  /// Loudest a piece can be set, in percent.
  static const int maxLevel = 200;

  final ArrangerPart part;

  /// What the style's author called it, or null in a style that does not say:
  /// [gmKey] then tells which it is.
  final String? name;

  /// Its place in the General MIDI kit.
  final int gmKey;

  /// Its keys and the voices of the style that play them.
  final List<int> keys;
  final List<int> voices;

  /// Tells it from the others of its style.
  String get id => '${part.name}_$gmKey';

  /// The drums that [style] plays, those struck most first.
  static List<DrumPiece> of(ArrangerStyle style) {
    // How often each key of each part is struck, and by which voices.
    final hits = <(ArrangerPart, int), int>{};
    for (final section in style.sections.values) {
      for (final note in section.notes) {
        final part = style.voices[note.voice].part;
        if (!part.isKit) continue;
        hits.update((part, note.key), (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final groups = <(ArrangerPart, Object), List<int>>{};
    for (final (part, key) in hits.keys) {
      final name = style.keyNames[part]?[key];
      (groups[(part, name ?? _gmGroup(key))] ??= []).add(key);
    }
    int count(DrumPiece piece) =>
        piece.keys.fold(0, (sum, key) => sum + hits[(piece.part, key)]!);
    return [
      for (final MapEntry(key: (part, _), value: keys) in groups.entries)
        DrumPiece._(
          part,
          style.keyNames[part]?[keys.first],
          (keys..sort()).first,
          keys,
          [
            for (final (index, voice) in style.voices.indexed)
              if (voice.part == part) index,
          ],
        ),
    ]..sort((a, b) => count(b).compareTo(count(a)));
  }

  /// Keys of General MIDI that are strokes of one instrument, by the first.
  static const Map<int, int> _sameDrum = {
    35: 36, 40: 38, 44: 42, 43: 41, 47: 45, 50: 48, 59: 51, 53: 51, 57: 49, //
    52: 49, 55: 49, 61: 60, 63: 62, 64: 62, 66: 65, 68: 67, 72: 71, 74: 73,
    77: 76, 79: 78, 81: 80, //
  };

  static int _gmGroup(int key) => _sameDrum[key] ?? key;
}
