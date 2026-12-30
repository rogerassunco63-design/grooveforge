import 'keyboard_mix.dart';
import 'song_stem.dart';

/// A song in the player's library, with what the player set for it.
///
/// Immutable: the library replaces it whole, so what is on screen and what is
/// saved never differ by half a change.
class Song {
  /// Creates a song kept in the library as [fileName].
  const Song({
    required this.id,
    required this.title,
    required this.fileName,
    this.folder = '',
    this.isFavourite = false,
    this.length = Duration.zero,
    this.speed = 1,
    this.semitones = 0,
    this.loopStart,
    this.loopEnd,
    this.stems,
  });

  /// Reads a song back from storage.
  factory Song.fromJson(Map<String, dynamic> json) => Song(
        id: json['id'] as String,
        title: json['title'] as String,
        fileName: json['file'] as String,
        folder: json['folder'] as String? ?? '',
        isFavourite: json['favourite'] == true,
        length: _duration(json['length']) ?? Duration.zero,
        speed: ((json['speed'] as num?)?.toDouble() ?? 1)
            .clamp(minSpeed, maxSpeed),
        semitones: ((json['semitones'] as num?)?.toInt() ?? 0)
            .clamp(-maxSemitones, maxSemitones),
        loopStart: _duration(json['loopStart']),
        loopEnd: _duration(json['loopEnd']),
        stems: _stemsFrom(json['stems']),
      );

  /// Slowest and fastest it can be played, as a part of the real speed.
  static const double minSpeed = 0.5;
  static const double maxSpeed = 1.5;

  /// Furthest it can be transposed either way: an octave.
  static const int maxSemitones = 12;

  final String id;
  final String title;

  /// Name of the original file, in the library's folder.
  final String fileName;

  /// Folder it was put in, or empty for none.
  final String folder;
  final bool isFavourite;

  /// Its length, known once it was opened.
  final Duration length;

  /// Speed it is played at, 1 as recorded, without changing the key.
  final double speed;

  /// Semitones it is transposed by, without changing the speed.
  final int semitones;

  /// The part to repeat; it is repeated when both are set.
  final Duration? loopStart;
  final Duration? loopEnd;

  /// How each instrument is mixed, once the song was split; null before.
  final Map<SongStem, KeyboardMix>? stems;

  /// Words a file's name puts after the song's: they say how it was recorded.
  static final RegExp _recording =
      RegExp(r'^(ao vivo|live|acústico|acoustic)', caseSensitive: false);

  /// The [title] taken apart: who sings, or empty, and the song. Files are
  /// mostly called "Artist - Song", or "Song - Live - Artist".
  ({String artist, String name}) get credits {
    final parts = title.split(' - ').map((part) => part.trim()).toList();
    final recording = parts.indexWhere(_recording.hasMatch);
    if (recording > 0 && recording < parts.length - 1) {
      return (
        artist: parts.sublist(recording + 1).join(' - '),
        name: parts.sublist(0, recording + 1).join(' - '),
      );
    }
    if (parts.length < 2 || recording == 1) return (artist: '', name: title);
    return (artist: parts.first, name: parts.sublist(1).join(' - '));
  }

  /// Whether a part of it is being repeated.
  bool get isLooping => loopStart != null && loopEnd != null;

  /// This song with some values replaced.
  Song copyWith({
    String? title,
    String? folder,
    bool? isFavourite,
    Duration? length,
    double? speed,
    int? semitones,
    Map<SongStem, KeyboardMix>? stems,
  }) =>
      Song(
        id: id,
        title: title ?? this.title,
        fileName: fileName,
        folder: folder ?? this.folder,
        isFavourite: isFavourite ?? this.isFavourite,
        length: length ?? this.length,
        speed: (speed ?? this.speed).clamp(minSpeed, maxSpeed),
        semitones:
            (semitones ?? this.semitones).clamp(-maxSemitones, maxSemitones),
        loopStart: loopStart,
        loopEnd: loopEnd,
        stems: stems ?? this.stems,
      );

  /// This song repeating from [start] to [end], or not when either is null.
  Song withLoop(Duration? start, Duration? end) => Song(
        id: id,
        title: title,
        fileName: fileName,
        folder: folder,
        isFavourite: isFavourite,
        length: length,
        speed: speed,
        semitones: semitones,
        loopStart: start,
        loopEnd: end,
        stems: stems,
      );

  /// This song whole again, as if it had never been split.
  Song withoutStems() => Song(
        id: id,
        title: title,
        fileName: fileName,
        folder: folder,
        isFavourite: isFavourite,
        length: length,
        speed: speed,
        semitones: semitones,
        loopStart: loopStart,
        loopEnd: loopEnd,
      );

  /// The song as stored; what was never changed is left out.
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'file': fileName,
        if (folder.isNotEmpty) 'folder': folder,
        if (isFavourite) 'favourite': true,
        if (length > Duration.zero) 'length': length.inMilliseconds,
        if (speed != 1) 'speed': speed,
        if (semitones != 0) 'semitones': semitones,
        if (loopStart != null) 'loopStart': loopStart!.inMilliseconds,
        if (loopEnd != null) 'loopEnd': loopEnd!.inMilliseconds,
        if (stems case final stems?)
          'stems': {
            for (final MapEntry(:key, :value) in stems.entries)
              key.name: value.toJson(),
          },
      };

  /// Reads the mix of every instrument, or null when there is none.
  static Map<SongStem, KeyboardMix>? _stemsFrom(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return {
      for (final stem in SongStem.values)
        stem: KeyboardMix.fromJson(
          json[stem.name] as Map<String, dynamic>? ?? const {},
        ),
    };
  }

  /// Reads milliseconds, or null.
  static Duration? _duration(Object? value) =>
      value is num ? Duration(milliseconds: value.toInt()) : null;
}

/// Songs in the order of a show.
class Setlist {
  /// Creates a setlist.
  const Setlist({required this.id, required this.name, this.songs = const []});

  /// Reads a setlist back from storage.
  factory Setlist.fromJson(Map<String, dynamic> json) => Setlist(
        id: json['id'] as String,
        name: json['name'] as String,
        songs: (json['songs'] as List<dynamic>? ?? const []).cast<String>(),
      );

  final String id;
  final String name;

  /// Ids of its songs.
  final List<String> songs;

  /// This setlist with another name or other songs.
  Setlist copyWith({String? name, List<String>? songs}) =>
      Setlist(id: id, name: name ?? this.name, songs: songs ?? this.songs);

  /// The setlist as stored.
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'songs': songs};
}
