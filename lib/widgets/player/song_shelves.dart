import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/song.dart';
import '../../services/song_library.dart';
import '../../services/song_player.dart';
import 'now_playing.dart' show songTime;

/// The library: its shelves, a search, and the songs.
class SongShelves extends StatefulWidget {
  /// Creates the library of [player].
  const SongShelves({
    super.key,
    required this.player,
    required this.onShelf,
    required this.onPlay,
  });

  final SongPlayer player;

  /// Told the shelf shown, where songs added now belong.
  final ValueChanged<SongShelf> onShelf;

  /// Called when a song is chosen, as it begins to open.
  final VoidCallback onPlay;

  @override
  State<SongShelves> createState() => _SongShelvesState();
}

/// What can be done to a folder or a setlist held down.
enum _ShelfAction { rename, delete }

/// What can be done to a song.
enum _SongAction { rename, move, addToSetlist, offSetlist, delete }

class _SongShelvesState extends State<SongShelves> {
  SongShelf _shelf = SongLibrary.all;
  String _query = '';

  SongPlayer get _player => widget.player;
  SongLibrary get _library => widget.player.library;

  /// Shows [shelf].
  void _show(SongShelf shelf) {
    setState(() => _shelf = shelf);
    widget.onShelf(shelf);
  }

  /// Plays [song], then those after it on the shelf.
  Future<void> _play(Song song, List<Song> shown) async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final opening = _player.playSong(
      song.id,
      queue: [for (final other in shown) other.id],
    );
    widget.onPlay();
    final plays = await opening;
    if (plays) return;
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.playerUnreadable(song.title))),
    );
  }

  // ─── Folders and setlists ─────────────────────────────────────────────────

  /// Creates a folder or a setlist, and shows it.
  Future<void> _create(SongShelfKind kind) async {
    final name = await _askName('');
    if (name == null) return;
    if (kind == SongShelfKind.folder) {
      _library.addFolder(name);
      _show((kind: kind, id: name));
    } else {
      _show((kind: kind, id: _library.addSetlist(name).id));
    }
  }

  /// Offers what can be done to [shelf], a folder or setlist called [name].
  Future<void> _editShelf(SongShelf shelf, String name) async {
    final l10n = AppLocalizations.of(context)!;
    final action = await _choose(name, [
      (_ShelfAction.rename, Icons.edit_outlined, l10n.rackRenameModule),
      (_ShelfAction.delete, Icons.delete_outline, l10n.rackRemove),
    ]);
    if (!mounted) return;
    switch (action) {
      case _ShelfAction.rename:
        final renamed = await _askName(name);
        if (renamed != null) _renameShelf(shelf, renamed);
      case _ShelfAction.delete:
        if (!await _confirm(name, l10n.playerDeleteShelf)) return;
        _removeShelf(shelf);
      case null:
        return;
    }
  }

  void _renameShelf(SongShelf shelf, String name) {
    if (shelf.kind == SongShelfKind.folder) {
      _library.renameFolder(shelf.id, name);
      _show((kind: shelf.kind, id: name));
    } else {
      _library.updateSetlist(shelf.id, (list) => list.copyWith(name: name));
    }
  }

  void _removeShelf(SongShelf shelf) {
    if (shelf.kind == SongShelfKind.folder) {
      _library.removeFolder(shelf.id);
    } else {
      _library.removeSetlist(shelf.id);
    }
    _show(SongLibrary.all);
  }

  // ─── Songs ────────────────────────────────────────────────────────────────

  /// Offers what can be done to [song].
  Future<void> _edit(Song song) async {
    final l10n = AppLocalizations.of(context)!;
    final isOnSetlist = _shelf.kind == SongShelfKind.setlist;
    final action = await _choose(song.title, [
      (_SongAction.rename, Icons.edit_outlined, l10n.rackRenameModule),
      (_SongAction.move, Icons.folder_outlined, l10n.playerMoveTo),
      (_SongAction.addToSetlist, Icons.playlist_add, l10n.playerAddToSetlist),
      if (isOnSetlist)
        (
          _SongAction.offSetlist,
          Icons.playlist_remove,
          l10n.playerOffSetlist,
        ),
      (_SongAction.delete, Icons.delete_outline, l10n.rackRemove),
    ]);
    if (!mounted) return;
    switch (action) {
      case _SongAction.rename:
        final title = await _askName(song.title);
        if (title != null) _library.update(song.copyWith(title: title));
      case _SongAction.move:
        await _move(song);
      case _SongAction.addToSetlist:
        await _addToSetlist(song);
      case _SongAction.offSetlist:
        _library.updateSetlist(
          _shelf.id,
          (list) => list.copyWith(songs: [...list.songs]..remove(song.id)),
        );
      case _SongAction.delete:
        final isSure = await _confirm(song.title, l10n.playerDeleteSong);
        if (isSure) await _player.removeSong(song.id);
      case null:
        return;
    }
  }

  /// Has the player choose a folder for [song], or a new one.
  Future<void> _move(Song song) async {
    final l10n = AppLocalizations.of(context)!;
    final folder = await _choose<String>(l10n.playerMoveTo, [
      ('', Icons.folder_off_outlined, l10n.playerNoFolder),
      for (final folder in _library.folders)
        (folder, Icons.folder_outlined, folder),
      (_new, Icons.create_new_folder_outlined, l10n.playerNewFolder),
    ]);
    if (folder == null || !mounted) return;
    final name = folder == _new ? await _askName('') : folder;
    if (name == null) return;
    if (folder == _new) _library.addFolder(name);
    _library.update(song.copyWith(folder: name));
  }

  /// Puts [song] at the end of a setlist the player chooses, or of a new one.
  Future<void> _addToSetlist(Song song) async {
    final l10n = AppLocalizations.of(context)!;
    final id = await _choose<String>(l10n.playerAddToSetlist, [
      for (final list in _library.setlists)
        (list.id, Icons.queue_music, list.name),
      (_new, Icons.playlist_add, l10n.playerNewSetlist),
    ]);
    if (id == null || !mounted) return;
    final name = id == _new ? await _askName('') : null;
    if (id == _new && name == null) return;
    final target = name == null ? id : _library.addSetlist(name).id;
    _library.updateSetlist(
      target,
      (list) => list.copyWith(songs: [...list.songs, song.id]),
    );
  }

  /// Stands for "a new one" among names and ids: neither can hold a line break.
  static const String _new = '\n';

  // ─── Questions ────────────────────────────────────────────────────────────

  /// Asks to choose one of [choices], under [title].
  Future<T?> _choose<T>(String title, List<(T, IconData, String)> choices) =>
      showModalBottomSheet<T>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            for (final (value, icon, label) in choices)
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                onTap: () => Navigator.pop(context, value),
              ),
          ],
        ),
      );

  /// Asks for a name; null when the player backs out.
  Future<String?> _askName(String name) => showDialog<String>(
        context: context,
        builder: (_) => _NameDialog(name: name),
      );

  /// Asks whether to delete [name], saying what [follows].
  Future<bool> _confirm(String name, String follows) async {
    final l10n = AppLocalizations.of(context)!;
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.playerDeleteTitle(name)),
        content: Text(follows),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.actionCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.rackRemove),
          ),
        ],
      ),
    );
    return answer ?? false;
  }

  // ─── Layout ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_library, _player]),
        builder: (context, _) {
          final songs = _library.songsOn(_shelf, query: _query);
          return Column(
            children: [
              SizedBox(height: 44, child: _buildShelves()),
              _buildSearch(),
              // The band of the song that plays is painted on the nearest
              // Material: one of the list's own, or it would show beyond it.
              Expanded(
                child: Material(
                  type: MaterialType.transparency,
                  clipBehavior: Clip.hardEdge,
                  child: _buildSongs(songs),
                ),
              ),
            ],
          );
        },
      );

  /// Every shelf in a line, and the button that adds one.
  Widget _buildShelves() {
    final l10n = AppLocalizations.of(context)!;
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        _chip(SongLibrary.all, l10n.playerAll, Icons.library_music),
        _chip(
          (kind: SongShelfKind.favourites, id: ''),
          l10n.playerFavourites,
          Icons.star,
        ),
        for (final list in _library.setlists)
          _chip(
            (kind: SongShelfKind.setlist, id: list.id),
            list.name,
            Icons.queue_music,
          ),
        for (final folder in _library.folders)
          _chip((kind: SongShelfKind.folder, id: folder), folder, Icons.folder),
        PopupMenuButton<SongShelfKind>(
          icon: const Icon(Icons.create_new_folder_outlined),
          onSelected: _create,
          itemBuilder: (_) => [
            PopupMenuItem(
              value: SongShelfKind.folder,
              child: Text(l10n.playerNewFolder),
            ),
            PopupMenuItem(
              value: SongShelfKind.setlist,
              child: Text(l10n.playerNewSetlist),
            ),
          ],
        ),
      ],
    );
  }

  /// The button of [shelf]. Held down, one the player made can be changed.
  Widget _chip(SongShelf shelf, String name, IconData icon) {
    final isOwn = shelf.kind == SongShelfKind.folder ||
        shelf.kind == SongShelfKind.setlist;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: GestureDetector(
        onLongPress: isOwn ? () => _editShelf(shelf, name) : null,
        child: ChoiceChip(
          avatar: Icon(icon, size: 18),
          showCheckmark: false,
          label: Text(name),
          selected: _shelf == shelf,
          onSelected: (_) => _show(shelf),
        ),
      ),
    );
  }

  Widget _buildSearch() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: SizedBox(
          height: 38,
          child: TextField(
            onChanged: (text) => setState(() => _query = text),
            decoration: InputDecoration(
              hintText: AppLocalizations.of(context)!.playerSearch,
              prefixIcon: const Icon(Icons.search, size: 20),
              contentPadding: EdgeInsets.zero,
              filled: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(19),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
      );

  /// The songs; those of a setlist can be dragged into order, unless a search
  /// hides some of them.
  Widget _buildSongs(List<Song> songs) {
    if (songs.isEmpty) {
      return Center(child: Text(AppLocalizations.of(context)!.playerEmpty));
    }
    if (_shelf.kind == SongShelfKind.setlist && _query.trim().isEmpty) {
      return ReorderableListView.builder(
        itemCount: songs.length,
        onReorderItem: (from, to) => _reorder(songs, from, to),
        itemBuilder: (_, index) => _tile(songs, index, isNumbered: true),
      );
    }
    return ListView.builder(
      itemCount: songs.length,
      itemBuilder: (_, index) => _tile(songs, index, isNumbered: false),
    );
  }

  /// Moves a song of the setlist to the place it was dropped at.
  void _reorder(List<Song> songs, int from, int to) {
    final ids = [for (final song in songs) song.id];
    final id = ids.removeAt(from);
    ids.insert(to, id);
    _library.updateSetlist(_shelf.id, (list) => list.copyWith(songs: ids));
  }

  /// The line of the song at [index].
  Widget _tile(List<Song> songs, int index, {required bool isNumbered}) {
    final l10n = AppLocalizations.of(context)!;
    final song = songs[index];
    final isCurrent = song.id == _player.song?.id;
    return ListTile(
      // The same song can be twice on a setlist.
      key: ValueKey((song.id, index)),
      dense: true,
      selected: isCurrent,
      selectedColor: Colors.amber,
      selectedTileColor: Colors.amber.withValues(alpha: 0.12),
      leading: isCurrent
          ? Icon(_player.isPlaying ? Icons.equalizer : Icons.pause)
          : (isNumbered
              ? SizedBox(
                  width: 24,
                  child: Text('${index + 1}', textAlign: TextAlign.center),
                )
              : const Icon(Icons.music_note)),
      title: Text(
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15),
      ),
      subtitle:
          song.length > Duration.zero ? Text(songTime(song.length)) : null,
      onTap: () => _play(song, songs),
      onLongPress: isNumbered ? null : () => _edit(song),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: Icon(song.isFavourite ? Icons.star : Icons.star_border),
            color: song.isFavourite ? Colors.amber : null,
            tooltip: l10n.playerFavourite,
            onPressed: () => _library.update(
              song.copyWith(isFavourite: !song.isFavourite),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.more_vert),
            onPressed: () => _edit(song),
          ),
        ],
      ),
    );
  }
}

/// Asks for a name, ready to be typed over.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name});

  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.name)
        ..selection =
            TextSelection(baseOffset: 0, extentOffset: widget.name.length);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Closes with the name typed, unless it is blank.
  void _confirm() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      // The keyboard leaves little height to a phone on its side.
      scrollable: true,
      title: Text(l10n.playerName),
      content: TextField(
        controller: _name,
        autofocus: true,
        onSubmitted: (_) => _confirm(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.actionCancel),
        ),
        TextButton(onPressed: _confirm, child: Text(l10n.actionSave)),
      ],
    );
  }
}
