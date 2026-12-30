import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/song.dart';
import '../../screens/stems_screen.dart';
import '../../services/song_player.dart';
import '../../services/stem_model.dart';
import '../../services/stem_separator.dart';

/// Splits the song into its instruments, shows how far that is, then opens
/// their mixer.
class SplitButton extends StatelessWidget {
  /// Creates the button for [song].
  const SplitButton({super.key, required this.player, required this.song});

  final SongPlayer player;
  final Song song;

  /// As low as the title beside it: a phone on its side has no height to give.
  static const ButtonStyle _compact = ButtonStyle(
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  StemSeparator get _separator => StemSeparator.instance;

  /// Says what it takes, and splits the song if the player agrees.
  Future<void> _split(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final needsDownload = await _separator.needsDownload();
    if (!context.mounted) return;
    final agrees = await showDialog<bool>(
      context: context,
      builder: (_) => _SplitDialog(song: song, needsDownload: needsDownload),
    );
    if (agrees != true) return;
    final result = await _separator.separate(song.id);
    final message = switch (result) {
      StemResult.done => l10n.stemsDone(song.title),
      StemResult.noNetwork => l10n.stemsNoNetwork,
      StemResult.failed => l10n.stemsFailed,
      StemResult.cancelled => null,
    };
    if (message == null) return;
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (!_separator.isSupported) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: _separator,
      builder: (context, _) {
        if (_separator.songId == song.id) {
          return _SplitProgress(separator: _separator);
        }
        if (song.stems != null) {
          return FilledButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const StemsScreen()),
            ),
            style: _compact,
            icon: const Icon(Icons.tune),
            label: Text(l10n.stemsTitle),
          );
        }
        return OutlinedButton.icon(
          // One song at a time.
          onPressed: _separator.isBusy ? null : () => _split(context),
          style: _compact,
          icon: const Icon(Icons.call_split),
          label: Text(l10n.stemsSplit),
        );
      },
    );
  }
}

/// How far the separation is; a tap stops it.
class _SplitProgress extends StatelessWidget {
  const _SplitProgress({required this.separator});

  final StemSeparator separator;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isKnown = separator.stage != StemStage.preparing;
    final percent = l10n.playerPercent((separator.progress * 100).floor());
    final name = switch (separator.stage) {
      StemStage.downloading => l10n.stemsDownloading,
      StemStage.preparing => l10n.playerPreparing,
      StemStage.separating => l10n.stemsSeparating,
      StemStage.finishing => l10n.stemsFinishing,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 120,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(isKnown ? '$name $percent' : name),
              ),
              const SizedBox(height: 4),
              LinearProgressIndicator(
                value: isKnown ? separator.progress : null,
                color: Colors.amber,
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.close),
          tooltip: l10n.actionCancel,
          onPressed: separator.cancel,
        ),
      ],
    );
  }
}

/// Asks before splitting: it takes time, battery and room.
class _SplitDialog extends StatelessWidget {
  const _SplitDialog({required this.song, required this.needsDownload});

  final Song song;
  final bool needsDownload;

  /// Room the six instruments take, in megabytes: stereo, 16 bits, 48 kHz.
  int get _megabytes =>
      song.length.inSeconds * 48000 * 4 * 6 ~/ (1000 * 1000);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.stemsSplitTitle),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.stemsSplitTime),
          const SizedBox(height: 8),
          Text(l10n.stemsSplitRoom(_megabytes)),
          if (needsDownload) ...[
            const SizedBox(height: 8),
            Text(l10n.stemsSplitDownload(StemModel.megabytes)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.stemsSplit),
        ),
      ],
    );
  }
}
