import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/song.dart';
import '../services/song_analyser.dart';
import '../services/song_player.dart';
import '../services/stem_separator.dart';
import '../widgets/player/chord_row.dart';
import '../widgets/player/now_playing.dart';
import '../widgets/player/split_button.dart';
import '../widgets/player/stem_sliders.dart';

/// The song now open, on a phone: who and what it is, its chords, the level of
/// its instruments, and everything to play it.
class SongScreen extends StatelessWidget {
  /// Creates the screen of the song now open.
  const SongScreen({super.key});

  /// Under this height the phone lies on its side.
  static const double _short = 480;

  @override
  Widget build(BuildContext context) {
    final player = SongPlayer.instance;
    return ListenableBuilder(
      listenable: Listenable.merge(
        [player, SongAnalyser.instance, StemSeparator.instance],
      ),
      builder: (context, _) {
        final isShort = MediaQuery.sizeOf(context).height < _short;
        final song = player.song;
        return Scaffold(
          appBar: AppBar(
            toolbarHeight: isShort ? 48 : 64,
            titleSpacing: 0,
            title: _Title(player: player),
            actions: [
              if (isShort && song != null) ...[
                const ChordsButton(),
                const SizedBox(width: 8),
                SplitButton(player: player, song: song),
                const SizedBox(width: 12),
              ],
            ],
          ),
          body: SafeArea(
            top: false,
            child: isShort
                ? _Lying(player: player)
                : _Upright(player: player, song: song),
          ),
        );
      },
    );
  }
}

/// The song's name, over who sings it.
class _Title extends StatelessWidget {
  const _Title({required this.player});

  final SongPlayer player;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final credits = player.song?.credits;
    final artist = player.isOpening ? l10n.playerPreparing : credits?.artist;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          credits?.name ?? l10n.playerChoose,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
        ),
        if (artist != null && artist.isNotEmpty)
          Text(
            artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
      ],
    );
  }
}

/// The phone held upright: everything in one column, the buttons at the thumb.
class _Upright extends StatelessWidget {
  const _Upright({required this.player, required this.song});

  final SongPlayer player;
  final Song? song;

  @override
  Widget build(BuildContext context) {
    final song = this.song;
    return Column(
      children: [
        ChordRow(player: player, height: 60),
        if (song != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Flexible(child: ChordsButton()),
                const SizedBox(width: 12),
                Flexible(child: SplitButton(player: player, song: song)),
              ],
            ),
          ),
        Expanded(
          child: song?.stems == null
              ? const _WholeSong()
              : StemSliders(player: player),
        ),
        SongLoopRow(player: player),
        SongPositionBar(player: player),
        SongTransport(player: player),
        const SizedBox(height: 8),
        StretchRow(player: player),
        SongVolumeRow(player: player),
      ],
    );
  }
}

/// The phone on its side: moving in the song to the left, how it sounds to the
/// right.
class _Lying extends StatelessWidget {
  const _Lying({required this.player});

  final SongPlayer player;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          ChordRow(player: player, height: 60),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  flex: 6,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      SongPositionBar(player: player),
                      SongTransport(player: player),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  flex: 5,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      StretchRow(player: player),
                      SongLoopRow(player: player),
                      SongVolumeRow(player: player),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
}

/// Fills the place of the instruments, for a song that was not split, with
/// what splitting would give.
class _WholeSong extends StatelessWidget {
  const _WholeSong();

  @override
  Widget build(BuildContext context) {
    if (!StemSeparator.instance.isSupported) return const SizedBox.shrink();
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          children: [
            const Icon(Icons.call_split, size: 40, color: Colors.white38),
            const SizedBox(height: 8),
            Text(
              AppLocalizations.of(context)!.stemsInvite,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}
