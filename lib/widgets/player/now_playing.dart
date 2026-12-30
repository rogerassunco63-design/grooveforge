import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/song.dart';
import '../../screens/chords_screen.dart';
import '../../services/song_analyser.dart';
import '../../services/song_player.dart';
import 'chord_row.dart';
import 'split_button.dart';

/// A time as "3:07".
String songTime(Duration time) {
  final seconds = (time.inSeconds % 60).toString().padLeft(2, '0');
  return '${time.inMinutes}:$seconds';
}

/// The song now open, with everything to play it, beside the library: on a
/// tablet. On a phone it has a screen of its own, SongScreen.
class NowPlaying extends StatelessWidget {
  /// Creates the panel for [player].
  const NowPlaying({super.key, required this.player});

  final SongPlayer player;

  /// Width from which the buttons stand beside the title, and height from
  /// which there is room for the chords.
  static const double _wide = 420;
  static const double _tall = 600;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= _wide;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(child: _buildTitle(context)),
                    if (isWide) ..._buildTools(),
                  ],
                ),
              ),
              if (!isWide)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: _buildTools(),
                ),
              if (MediaQuery.sizeOf(context).height >= _tall)
                ChordRow(player: player),
              SongPositionBar(player: player),
              SongTransport(player: player),
              SongLoopRow(player: player),
              StretchRow(player: player),
              SongVolumeRow(player: player),
            ],
          );
        },
      );

  Widget _buildTitle(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Text(
      player.isOpening
          ? l10n.playerPreparing
          : player.song?.title ?? l10n.playerChoose,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
    );
  }

  /// What can be made of the song: its chords, its instruments.
  List<Widget> _buildTools() {
    final song = player.song;
    if (song == null) return const [];
    return [
      const ChordsButton(),
      const SizedBox(width: 8),
      SplitButton(player: player, song: song),
    ];
  }
}

/// Opens the chords of the song, where songs can be listened to.
class ChordsButton extends StatelessWidget {
  /// Creates the button.
  const ChordsButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!SongAnalyser.instance.isSupported) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const ChordsScreen()),
      ),
      style: SplitButton.compact,
      icon: const Icon(Icons.music_note),
      label: Text(AppLocalizations.of(context)!.chordsTitle),
    );
  }
}

/// Where the song is: a bar to move in it, and the times at either end.
class SongPositionBar extends StatefulWidget {
  /// Creates the bar of [player].
  const SongPositionBar({super.key, required this.player});

  final SongPlayer player;

  @override
  State<SongPositionBar> createState() => _SongPositionBarState();
}

class _SongPositionBarState extends State<SongPositionBar> {
  /// Where the finger is while it moves the bar. The song jumps once, when it
  /// is let go, rather than at each step on the way.
  double? _dragged;

  SongPlayer get _player => widget.player;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Duration>(
        valueListenable: _player.position,
        builder: (context, position, _) {
          final song = _player.song;
          final length = song?.length ?? Duration.zero;
          final end = length.inMilliseconds.toDouble();
          final at = (_dragged ?? position.inMilliseconds.toDouble())
              .clamp(0.0, end);
          final isReady = end > 0 && !_player.isOpening;
          return Row(
            children: [
              _time(Duration(milliseconds: at.round())),
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (song != null && song.isLooping && end > 0)
                      Positioned.fill(
                        child: CustomPaint(painter: _LoopPainter(song)),
                      ),
                    Slider(
                      value: at,
                      max: end > 0 ? end : 1,
                      activeColor: Colors.cyan,
                      onChanged:
                          isReady ? (to) => setState(() => _dragged = to) : null,
                      onChangeEnd: _jump,
                    ),
                  ],
                ),
              ),
              _time(length),
            ],
          );
        },
      );

  /// Moves the song to where the bar was let go.
  void _jump(double to) {
    _player.seek(Duration(milliseconds: to.round()));
    setState(() => _dragged = null);
  }

  Widget _time(Duration time) => SizedBox(
        width: 52,
        child: Text(songTime(time), textAlign: TextAlign.center),
      );
}

/// Shades the part being repeated, behind the position bar.
class _LoopPainter extends CustomPainter {
  _LoopPainter(this.song);

  final Song song;

  /// Room a [Slider] leaves on either side of its track.
  static const double _inset = 24;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - _inset * 2;
    double x(Duration time) =>
        _inset + width * time.inMilliseconds / song.length.inMilliseconds;
    canvas.drawRRect(
      RRect.fromLTRBR(
        x(song.loopStart!),
        size.height / 2 - 11,
        x(song.loopEnd!),
        size.height / 2 + 11,
        const Radius.circular(4),
      ),
      Paint()..color = Colors.amber.withValues(alpha: 0.35),
    );
  }

  @override
  bool shouldRepaint(_LoopPainter old) => old.song != song;
}

/// Play, and the ways to move.
class SongTransport extends StatelessWidget {
  /// Creates the buttons of [player].
  const SongTransport({super.key, required this.player});

  final SongPlayer player;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isReady = player.song != null && !player.isOpening;
    Widget button(IconData icon, String name, VoidCallback onPressed) =>
        Expanded(
          child: IconButton(
            iconSize: 34,
            icon: Icon(icon),
            tooltip: name,
            onPressed: isReady ? onPressed : null,
          ),
        );
    return SizedBox(
      height: 64,
      child: Row(
        children: [
          button(Icons.skip_previous, l10n.playerPrevious, player.previous),
          button(
            Icons.replay_10,
            l10n.playerBack,
            () => player.seekBy(-SongPlayer.skip),
          ),
          IconButton.filled(
            iconSize: 44,
            style: IconButton.styleFrom(
              backgroundColor: Colors.amber,
              foregroundColor: Colors.black,
            ),
            icon: Icon(player.isPlaying ? Icons.pause : Icons.play_arrow),
            tooltip: player.isPlaying ? l10n.playerPause : l10n.playerPlay,
            onPressed: isReady ? player.toggle : null,
          ),
          button(Icons.stop, l10n.playerStop, player.stop),
          button(
            Icons.forward_10,
            l10n.playerForward,
            () => player.seekBy(SongPlayer.skip),
          ),
          button(Icons.skip_next, l10n.playerNext, player.next),
        ],
      ),
    );
  }
}

/// The part to repeat, and what happens at the end.
class SongLoopRow extends StatelessWidget {
  /// Creates the row of [player].
  const SongLoopRow({super.key, required this.player});

  final SongPlayer player;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final song = player.song;
    final isReady = song != null && !player.isOpening;
    final start = song?.loopStart;
    final end = song?.loopEnd;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: _LoopButton(
              name: l10n.playerLoopFrom,
              place: start,
              onPressed: isReady ? player.setLoopStart : null,
            ),
          ),
          Expanded(
            child: _LoopButton(
              name: l10n.playerLoopTo,
              place: end,
              onPressed: isReady ? player.setLoopEnd : null,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: l10n.playerLoopOff,
            onPressed:
                isReady && (start != null || end != null)
                    ? player.clearLoop
                    : null,
          ),
          _EndButton(player: player),
        ],
      ),
    );
  }
}

/// Sets one end of the loop where the song is, and shows where it was set.
class _LoopButton extends StatelessWidget {
  const _LoopButton({
    required this.name,
    required this.place,
    required this.onPressed,
  });

  final String name;
  final Duration? place;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final place = this.place;
    return Padding(
      padding: const EdgeInsets.all(4),
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          backgroundColor: place == null ? Colors.white10 : Colors.amber,
          foregroundColor: place == null ? Colors.white : Colors.black,
        ),
        onPressed: onPressed,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(place == null ? name : songTime(place)),
        ),
      ),
    );
  }
}

/// What happens when the song is over; a tap goes to the next choice.
class _EndButton extends StatelessWidget {
  const _EndButton({required this.player});

  final SongPlayer player;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopupMenuButton<SongEnd>(
      initialValue: player.end,
      onSelected: player.setEnd,
      tooltip: _describe(l10n, player.end).$1,
      icon: Icon(
        _describe(l10n, player.end).$2,
        color: player.end == SongEnd.stop ? null : Colors.cyan,
      ),
      itemBuilder: (_) => [
        for (final end in SongEnd.values)
          PopupMenuItem(
            value: end,
            child: Row(
              children: [
                Icon(_describe(l10n, end).$2),
                const SizedBox(width: 12),
                Flexible(child: Text(_describe(l10n, end).$1)),
              ],
            ),
          ),
      ],
    );
  }

  /// The name and picture of [end].
  static (String, IconData) _describe(AppLocalizations l10n, SongEnd end) =>
      switch (end) {
        SongEnd.stop => (l10n.playerEndStop, Icons.keyboard_tab),
        SongEnd.repeat => (l10n.playerEndRepeat, Icons.repeat_one),
        SongEnd.next => (l10n.playerEndNext, Icons.playlist_play),
      };
}

/// Speed and key, each without changing the other.
///
/// The key by its name once the song was listened to, with how far it is from
/// the original; until then, only the latter.
class StretchRow extends StatelessWidget {
  /// Creates the row for [player].
  const StretchRow({super.key, required this.player});

  final SongPlayer player;

  /// How much one tap changes the speed.
  static const double _step = 0.05;

  /// Moves the speed by [step], kept to round numbers.
  void _changeSpeed(Song song, double step) => player.setStretch(
        speed: ((song.speed + step) / _step).round() * _step,
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final song = player.song;
    final semitones = song?.semitones ?? 0;
    final steps = semitones > 0 ? '+$semitones' : '$semitones';
    final key = SongAnalyser.instance.of(song)?.key.transposed(semitones).name;
    return Row(
      children: [
        Expanded(
          child: _Stepper(
            name: l10n.playerSpeed,
            value: l10n.playerPercent(((song?.speed ?? 1) * 100).round()),
            isChanged: (song?.speed ?? 1) != 1,
            downName: l10n.playerSlower,
            upName: l10n.playerFaster,
            onDown: song == null ? null : () => _changeSpeed(song, -_step),
            onUp: song == null ? null : () => _changeSpeed(song, _step),
            onReset: () => player.setStretch(speed: 1),
          ),
        ),
        Expanded(
          child: _Stepper(
            name: l10n.playerKey,
            value: key ?? steps,
            detail: key == null || semitones == 0 ? null : steps,
            isChanged: semitones != 0,
            downName: l10n.mixerTransposeDown,
            upName: l10n.mixerTransposeUp,
            onDown: song == null
                ? null
                : () => player.setStretch(semitones: semitones - 1),
            onUp: song == null
                ? null
                : () => player.setStretch(semitones: semitones + 1),
            onReset: () => player.setStretch(semitones: 0),
          ),
        ),
      ],
    );
  }
}

/// A value between two buttons. A tap on it puts it back.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.name,
    required this.value,
    this.detail,
    required this.isChanged,
    required this.downName,
    required this.upName,
    required this.onDown,
    required this.onUp,
    required this.onReset,
  });

  final String name;
  final String value;

  /// What else to say of it, smaller.
  final String? detail;

  /// Whether it is not as recorded, which lights it.
  final bool isChanged;
  final String downName;
  final String upName;
  final VoidCallback? onDown;
  final VoidCallback? onUp;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          IconButton(
            icon: const Icon(Icons.remove),
            tooltip: downName,
            onPressed: onDown,
          ),
          Expanded(
            child: InkWell(
              onTap: isChanged ? onReset : null,
              child: Column(
                children: [
                  Text(
                    name,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                  Text.rich(
                    TextSpan(
                      text: value,
                      children: [
                        if (detail != null)
                          TextSpan(
                            text: '  $detail',
                            style: const TextStyle(fontSize: 12),
                          ),
                      ],
                    ),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: isChanged ? Colors.amber : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: upName,
            onPressed: onUp,
          ),
        ],
      );
}

/// The level of the songs, apart from the instruments'.
class SongVolumeRow extends StatelessWidget {
  /// Creates the row of [player].
  const SongVolumeRow({super.key, required this.player});

  final SongPlayer player;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          const SizedBox(width: 52, child: Icon(Icons.volume_up)),
          Expanded(
            child: Slider(
              value: player.volume.toDouble(),
              max: 127,
              activeColor: Colors.amber,
              onChanged: (value) => player.setVolume(value.round()),
            ),
          ),
          SizedBox(
            width: 52,
            child: Text('${player.volume}', textAlign: TextAlign.center),
          ),
        ],
      );
}
