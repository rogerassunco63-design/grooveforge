import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/song_player.dart';

/// The song now open in one line, wherever the player's own screen is not: its
/// title, how far it is, and the button that matters. A tap opens the player.
class MiniPlayer extends StatelessWidget {
  /// Creates the line for [player].
  const MiniPlayer({super.key, required this.player, required this.onOpen});

  final SongPlayer player;

  /// Opens the player's screen.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final song = player.song;
    if (song == null) return const SizedBox.shrink();
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          IconButton(
            icon: Icon(player.isPlaying ? Icons.pause : Icons.play_arrow),
            color: Colors.amber,
            tooltip: player.isPlaying ? l10n.playerPause : l10n.playerPlay,
            onPressed: player.isOpening ? null : player.toggle,
          ),
          Expanded(
            child: InkWell(
              onTap: onOpen,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 4),
                  _Progress(player: player),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}

/// How far the song is, as a thin line; moving by itself while it is prepared.
class _Progress extends StatelessWidget {
  const _Progress({required this.player});

  final SongPlayer player;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Duration>(
        valueListenable: player.position,
        builder: (context, position, _) {
          final length = player.song?.length ?? Duration.zero;
          final isKnown = length > Duration.zero && !player.isOpening;
          return LinearProgressIndicator(
            minHeight: 3,
            color: Colors.cyan,
            backgroundColor: Colors.white12,
            value: isKnown
                ? position.inMilliseconds / length.inMilliseconds
                : (player.isOpening ? null : 0),
          );
        },
      );
}
