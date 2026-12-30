/// An instrument a song is split into, in the order they are shown.
enum SongStem {
  vocals,
  drums,
  bass,
  piano,
  guitar,
  other;

  /// The order in which the network gives them, that of its training.
  static const List<SongStem> networkOrder = [
    drums,
    bass,
    other,
    vocals,
    guitar,
    piano,
  ];
}
