import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/song.dart';
import '../services/file_picker_service.dart';
import '../services/mixer_controls.dart';
import '../services/platform_media_decoder.dart';
import '../services/rack_state.dart';
import '../services/song_analyser.dart';
import '../services/song_library.dart';
import '../services/song_player.dart';
import '../services/stem_separator.dart';
import '../widgets/mixer/mixer_learn_strip.dart';
import '../widgets/player/mini_player.dart';
import '../widgets/player/now_playing.dart';
import '../widgets/player/song_shelves.dart';
import '../widgets/player/split_button.dart';
import 'song_screen.dart';

/// The song player: the library and, on a tablet, the song now open beside
/// it. On a phone the song has a screen of its own, over this one.
///
/// Leaving it stops nothing: the song goes on under the mixer, which shows it
/// in one line.
class PlayerScreen extends StatefulWidget {
  /// Creates the player's screen.
  const PlayerScreen({super.key});

  /// Smallest sides of a screen with room for the song beside the library.
  static const Size _beside = Size(900, 600);

  /// Whether the song is shown beside the library on this screen.
  static bool showsSong(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width >= _beside.width && size.height >= _beside.height;
  }

  /// Opens the song that plays, over the library it is from.
  static void openSong(BuildContext context) {
    final navigator = Navigator.of(context);
    final isBeside = showsSong(context);
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const PlayerScreen()),
    );
    if (isBeside) return;
    navigator.push(MaterialPageRoute<void>(builder: (_) => const SongScreen()));
  }

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  /// Under this height the title bar shrinks: a phone lying on its side.
  static const double _short = 480;

  final SongPlayer _player = SongPlayer.instance;
  late final MixerControls _controls = context.read<RackState>().mixer.controls;

  SongShelf _shelf = SongLibrary.all;
  bool _isAdding = false;

  /// Id of the song last seen open.
  String? _shown;

  @override
  void initState() {
    super.initState();
    _prepare();
    _player.addListener(_findKey);
  }

  /// Reads what is kept, and has songs split long ago take less room.
  Future<void> _prepare() async {
    await _player.library.load();
    await SongAnalyser.instance.loadSettings();
    await StemSeparator.instance.packOldSongs();
  }

  /// Shows the song that plays, unless it already is.
  void _openSong() {
    if (PlayerScreen.showsSong(context)) return;
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const SongScreen()),
    );
  }

  /// Has a song just opened listened to, for its key and chords. Once it is
  /// ready to play, which comes first.
  void _findKey() {
    final id = _player.song?.id;
    if (id == null || id == _shown || _player.isOpening) return;
    _shown = id;
    SongAnalyser.instance.prepare(id);
  }

  @override
  void dispose() {
    _player.removeListener(_findKey);
    _controls.setLearning(false);
    super.dispose();
  }

  /// Copies in the files the player chooses, onto the shelf shown.
  Future<void> _add() async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final paths = await FilePickerService.pickFiles(
      allowedExtensions: PlatformMediaDecoder.pickableExtensions,
    );
    if (paths.isEmpty || !mounted) return;
    setState(() => _isAdding = true);
    try {
      final songs = await _addToShelf(paths);
      await FilePickerService.clearCopies();
      if (mounted) await SplitButton.offer(context, songs);
    } on FileSystemException {
      messenger.showSnackBar(SnackBar(content: Text(l10n.sfzNoSpace)));
    } finally {
      if (mounted) setState(() => _isAdding = false);
    }
  }

  /// Adds the files at [paths] to the library, and to the shelf shown.
  Future<List<Song>> _addToShelf(List<String> paths) async {
    final shelf = _shelf;
    final songs = await _player.library.add(
      paths,
      folder: shelf.kind == SongShelfKind.folder ? shelf.id : '',
    );
    if (shelf.kind != SongShelfKind.setlist) return songs;
    _player.library.updateSetlist(
      shelf.id,
      (list) => list.copyWith(
        songs: [...list.songs, for (final song in songs) song.id],
      ),
    );
    return songs;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_player, _controls, SongAnalyser.instance]),
        builder: (context, _) {
          final size = MediaQuery.sizeOf(context);
          final barHeight = size.height < _short ? 40.0 : null;
          return Scaffold(
            // The keyboard covers the song's buttons rather than squeezing
            // them: only the search needs it.
            resizeToAvoidBottomInset: false,
            appBar: _controls.isLearning
                ? buildLearningBar(context, _controls, height: barHeight)
                : _bar(barHeight),
            body: SafeArea(
              top: false,
              child: PlayerScreen.showsSong(context)
                  ? _buildWide()
                  : _buildPhone(size),
            ),
          );
        },
      );

  AppBar _bar(double? height) {
    final l10n = AppLocalizations.of(context)!;
    return AppBar(
      toolbarHeight: height,
      // Upright, a phone has little room beside the button.
      titleSpacing: 4,
      title: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(l10n.playerTitle),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.settings_input_component),
          tooltip: l10n.mixerLearn,
          onPressed: () => _controls.setLearning(true),
        ),
        TextButton.icon(
          onPressed: _isAdding ? null : _add,
          icon: _isAdding
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.add),
          label: Text(l10n.playerAdd),
        ),
      ],
    );
  }

  Widget _buildWide() => Row(
        children: [
          Expanded(flex: 5, child: _shelves()),
          const VerticalDivider(width: 1),
          Expanded(
            flex: 6,
            child: _controls.isLearning
                ? _buildLinks()
                : Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: NowPlaying(player: _player),
                    ),
                  ),
          ),
        ],
      );

  /// The library alone, over the line of the song that plays. While buttons
  /// are linked, what they can do takes the library's place on a phone on its
  /// side, and half of it upright.
  Widget _buildPhone(Size size) => Column(
        children: [
          if (!_controls.isLearning || size.height >= _short)
            Expanded(child: _shelves()),
          if (_controls.isLearning)
            Expanded(child: _buildLinks())
          else if (_player.song != null)
            ColoredBox(
              color: const Color(0xFF2A2833),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: MiniPlayer(player: _player, onOpen: _openSong),
              ),
            ),
        ],
      );

  Widget _shelves() => SongShelves(
        player: _player,
        onShelf: (shelf) => _shelf = shelf,
        onPlay: _openSong,
      );

  /// What the controller's buttons can do here, to be linked.
  Widget _buildLinks() => Row(
        children: [
          for (final targets in MixerLearnStrip.songTargets)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: MixerLearnStrip(
                  controls: _controls,
                  title: AppLocalizations.of(context)!.playerTitle,
                  color: Colors.cyan,
                  targets: targets,
                ),
              ),
            ),
        ],
      );
}
