import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/song.dart';
import '../../screens/stems_screen.dart';
import '../../services/song_player.dart';
import '../../services/stem_separator.dart';

/// Splits the song into its instruments, shows how far that is, then opens
/// their mixer.
class SplitButton extends StatelessWidget {
  /// Creates the button for [song].
  const SplitButton({super.key, required this.player, required this.song});

  final SongPlayer player;
  final Song song;

  /// As low as the title beside it: a phone on its side has no height to give.
  static const ButtonStyle compact = ButtonStyle(
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  StemSeparator get _separator => StemSeparator.instance;

  /// Asks whether to split [songs], just added, and does if so.
  static Future<void> offer(BuildContext context, List<Song> songs) async {
    if (songs.isEmpty || !StemSeparator.instance.isSupported) return;
    if (!await _asks(context)) return;
    StemSeparator.instance.enqueue([for (final song in songs) song.id]);
  }

  /// Says what splitting takes. Returns whether the player agrees.
  static Future<bool> _asks(BuildContext context) async {
    final isGentle = await StemSeparator.instance.isGentle();
    if (!context.mounted) return false;
    final agrees = await showDialog<bool>(
      context: context,
      builder: (_) => _SplitDialog(isGentle: isGentle),
    );
    return agrees ?? false;
  }

  /// Splits the song, or puts it behind the one that is being split, if the
  /// player agrees.
  Future<void> _split(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    if (!await _asks(context)) return;
    if (_separator.isBusy) return _separator.enqueue([song.id]);
    final result = await _separator.separate(song.id);
    final message = switch (result) {
      StemResult.done => l10n.stemsDone(song.title),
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
            style: compact,
            icon: const Icon(Icons.tune),
            label: Text(l10n.stemsTitle),
          );
        }
        if (_separator.isWaiting(song.id)) {
          return OutlinedButton.icon(
            onPressed: () => _separator.dequeue(song.id),
            style: compact,
            icon: const Icon(Icons.close),
            label: Text(l10n.stemsWaiting),
          );
        }
        return OutlinedButton.icon(
          onPressed: () => _split(context),
          style: compact,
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
      StemStage.preparing => l10n.playerPreparing,
      StemStage.separating => l10n.stemsSeparating,
      StemStage.finishing => l10n.stemsFinishing,
    };
    final timeLeft = separator.timeLeft;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 130,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  [
                    isKnown ? '$name $percent' : name,
                    if (timeLeft != null)
                      l10n.stemsTimeLeft((timeLeft.inSeconds / 60).ceil()),
                  ].join(' · '),
                ),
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
class _SplitDialog extends StatefulWidget {
  const _SplitDialog({required this.isGentle});

  /// Whether the last song was split with less heat.
  final bool isGentle;

  @override
  State<_SplitDialog> createState() => _SplitDialogState();
}

class _SplitDialogState extends State<_SplitDialog> {
  late bool _isGentle = widget.isGentle;

  /// Remembers the choice, and closes.
  Future<void> _agree() async {
    final navigator = Navigator.of(context);
    await StemSeparator.instance.setGentle(_isGentle);
    navigator.pop(true);
  }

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
          Text(l10n.stemsSplitRoom),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.stemsGentle),
            subtitle: Text(l10n.stemsGentleHint),
            value: _isGentle,
            onChanged: (value) => setState(() => _isGentle = value),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.stemsLater),
        ),
        FilledButton(onPressed: _agree, child: Text(l10n.stemsSplit)),
      ],
    );
  }
}
