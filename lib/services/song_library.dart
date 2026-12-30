import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';
import '../models/song_stem.dart';
import 'song_audio.dart';

/// What a shelf of the library holds.
enum SongShelfKind { all, favourites, folder, setlist }

/// One way of looking at the library. [id] is the folder's name or the
/// setlist's id.
typedef SongShelf = ({SongShelfKind kind, String id});

/// The player's songs, folders and setlists, with a copy of every file: a song
/// must play on stage without a network, and whatever became of the original.
class SongLibrary extends ChangeNotifier {
  /// Creates a library kept in [root], or in the app's storage by default.
  SongLibrary({Directory? root}) : _root = root;

  /// The app's own instance.
  static SongLibrary instance = SongLibrary();

  /// The shelf with every song.
  static const SongShelf all = (kind: SongShelfKind.all, id: '');

  Directory? _root;
  Future<void>? _loading;
  Timer? _saveTimer;
  Future<void> _saving = Future.value();

  final Map<String, Song> _songs = {};
  final List<String> _folders = [];
  final List<Setlist> _setlists = [];
  int _lastId = 0;

  /// Names of the folders, in alphabetical order.
  List<String> get folders => List.unmodifiable(_folders);

  /// The setlists, oldest first.
  List<Setlist> get setlists => List.unmodifiable(_setlists);

  /// The song [id], or null when it is gone.
  Song? operator [](String? id) => _songs[id];

  /// The songs on [shelf] whose title holds [query].
  List<Song> songsOn(SongShelf shelf, {String query = ''}) {
    final wanted = query.trim().toLowerCase();
    return [
      for (final song in _shelved(shelf))
        if (song.title.toLowerCase().contains(wanted)) song,
    ];
  }

  /// Every song on [shelf]: a setlist in its order, the rest by title.
  Iterable<Song> _shelved(SongShelf shelf) {
    if (shelf.kind == SongShelfKind.setlist) {
      final ids = _setlistById(shelf.id)?.songs ?? const <String>[];
      return ids.map((id) => _songs[id]).nonNulls;
    }
    final songs = _songs.values.where(
      (song) => switch (shelf.kind) {
        SongShelfKind.favourites => song.isFavourite,
        SongShelfKind.folder => song.folder == shelf.id,
        _ => true,
      },
    );
    return songs.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  Setlist? _setlistById(String id) =>
      _setlists.where((list) => list.id == id).firstOrNull;

  // ─── Songs ────────────────────────────────────────────────────────────────

  /// Copies the files at [paths] in, into [folder], and returns their songs.
  Future<List<Song>> add(List<String> paths, {String folder = ''}) async {
    await load();
    final files = await _filesFolder();
    final added = <Song>[];
    for (final path in paths) {
      final id = _newId();
      final fileName = '$id${p.extension(path).toLowerCase()}';
      await File(path).copy(p.join(files.path, fileName));
      final song = Song(
        id: id,
        title: p.basenameWithoutExtension(path),
        fileName: fileName,
        folder: folder,
      );
      _songs[id] = song;
      added.add(song);
    }
    _changed();
    return added;
  }

  /// Replaces the song with the same id as [song], if it is still here.
  void update(Song song) {
    if (!_songs.containsKey(song.id)) return;
    _songs[song.id] = song;
    _changed();
  }

  /// Deletes the song [id], its file, and its place in every setlist.
  Future<void> remove(String id) async {
    final song = _songs.remove(id);
    if (song == null) return;
    for (final (index, list) in _setlists.indexed) {
      _setlists[index] =
          list.copyWith(songs: list.songs.where((s) => s != id).toList());
    }
    _changed();
    final file = File(await pathOf(song));
    if (file.existsSync()) await file.delete();
    final analysis = await analysisFile(id);
    if (analysis.existsSync()) await analysis.delete();
    await _deleteStems(id);
  }

  /// Where what was found by listening to the song [id] is kept. Apart from
  /// the library's own file, which is written whole at every change.
  Future<File> analysisFile(String id) async {
    final folder = Directory(p.join((await _rootFolder()).path, 'analysis'));
    await folder.create(recursive: true);
    return File(p.join(folder.path, '$id.json'));
  }

  // ─── Instruments ──────────────────────────────────────────────────────────

  /// Rate at which the instruments of a song are kept, that of most devices.
  static const int stemRate = 48000;

  /// Where the instruments of the song [id] are, one packed file each, or a
  /// WAV if it was split before those.
  Future<Directory> stemFolder(String id) async =>
      Directory(p.join((await _rootFolder()).path, 'stems', id));

  /// The files of the instruments of [song], in [SongStem]'s order.
  Future<List<String>> stemPaths(Song song) async {
    final folder = await stemFolder(song.id);
    return [
      for (final stem in SongStem.values) _stemPath(folder, stem.name),
    ];
  }

  static String _stemPath(Directory folder, String name) {
    final old = p.join(folder.path, '$name.wav');
    return File(old).existsSync()
        ? old
        : p.join(folder.path, '$name${SongAudio.packedExtension}');
  }

  /// Makes the song [id] whole again, and frees the room its instruments took.
  Future<void> removeStems(String id) async {
    final song = _songs[id];
    if (song != null) update(song.withoutStems());
    await _deleteStems(id);
  }

  Future<void> _deleteStems(String id) async {
    final folder = await stemFolder(id);
    if (folder.existsSync()) await folder.delete(recursive: true);
  }

  /// Where the original file of [song] is.
  Future<String> pathOf(Song song) async =>
      p.join((await _filesFolder()).path, song.fileName);

  // ─── Folders ──────────────────────────────────────────────────────────────

  /// Creates the folder [name], unless there is one already.
  void addFolder(String name) {
    if (name.isEmpty || _folders.contains(name)) return;
    _folders
      ..add(name)
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    _changed();
  }

  /// Renames [folder]. Into one that exists, the two become one.
  void renameFolder(String folder, String name) {
    if (name.isEmpty || name == folder) return;
    addFolder(name);
    _emptyFolder(folder, into: name);
  }

  /// Removes [folder]; its songs stay, in no folder.
  void removeFolder(String folder) => _emptyFolder(folder, into: '');

  /// Moves the songs of [folder] and removes it.
  void _emptyFolder(String folder, {required String into}) {
    for (final song in _songs.values.toList()) {
      if (song.folder == folder) _songs[song.id] = song.copyWith(folder: into);
    }
    _folders.remove(folder);
    _changed();
  }

  // ─── Setlists ─────────────────────────────────────────────────────────────

  /// Creates a setlist called [name].
  Setlist addSetlist(String name) {
    final list = Setlist(id: _newId(), name: name);
    _setlists.add(list);
    _changed();
    return list;
  }

  /// Replaces the setlist [id] with what [change] makes of it.
  void updateSetlist(String id, Setlist Function(Setlist list) change) {
    final index = _setlists.indexWhere((list) => list.id == id);
    if (index == -1) return;
    _setlists[index] = change(_setlists[index]);
    _changed();
  }

  /// Removes the setlist [id]; its songs stay in the library.
  void removeSetlist(String id) {
    _setlists.removeWhere((list) => list.id == id);
    _changed();
  }

  // ─── Storage ──────────────────────────────────────────────────────────────

  /// Reads the library once; later calls wait for the first.
  Future<void> load() => _loading ??= _read();

  Future<void> _read() async {
    final file = await _indexFile();
    if (!file.existsSync()) return;
    try {
      final json = jsonDecode(await file.readAsString()) as Map;
      for (final song in json['songs'] as List) {
        final read = Song.fromJson(song as Map<String, dynamic>);
        _songs[read.id] = read;
      }
      _folders.addAll((json['folders'] as List).cast<String>());
      for (final list in json['setlists'] as List) {
        _setlists.add(Setlist.fromJson(list as Map<String, dynamic>));
      }
    } catch (error) {
      debugPrint('SongLibrary: damaged index: $error');
    }
    notifyListeners();
  }

  /// Tells listeners, and saves a little later: a knob turned sends dozens of
  /// changes a second.
  void _changed() {
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), save);
  }

  /// Writes the library now, after any writing under way: two at once would
  /// take each other's file.
  Future<void> save() {
    _saveTimer?.cancel();
    // One that failed, with the device full, does not stop the next.
    return _saving = _saving.then((_) => _write(), onError: (_) => _write());
  }

  /// Through another file, so that a phone going flat halfway leaves the old
  /// one whole.
  Future<void> _write() async {
    final file = await _indexFile();
    final draft = File('${file.path}.new');
    await draft.writeAsString(
      jsonEncode({
        'songs': [for (final song in _songs.values) song.toJson()],
        'folders': _folders,
        'setlists': [for (final list in _setlists) list.toJson()],
      }),
      flush: true,
    );
    await draft.rename(file.path);
  }

  Future<Directory> _rootFolder() async {
    final root = _root ??=
        Directory(p.join((await getApplicationSupportDirectory()).path, 'songs'));
    return root.create(recursive: true);
  }

  Future<File> _indexFile() async =>
      File(p.join((await _rootFolder()).path, 'library.json'));

  Future<Directory> _filesFolder() async =>
      Directory(p.join((await _rootFolder()).path, 'files'))
          .create(recursive: true);

  /// An id never used before, even for two songs added at once.
  String _newId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    _lastId = now > _lastId ? now : _lastId + 1;
    return _lastId.toRadixString(36);
  }
}
