import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/song.dart';
import '../models/song_analysis.dart';
import '../services/song_analyser.dart';
import '../services/song_player.dart';
import '../widgets/player/chord_row.dart';
import '../widgets/player/mini_player.dart';
import '../widgets/player/now_playing.dart' show SongPositionBar, StretchRow;

/// The chords of the song now open, large enough to read from a stand: the one
/// that sounds, the next, and those of the beats to come.
///
/// A song never listened to is listened to when it is shown here.
class ChordsScreen extends StatefulWidget {
  /// Creates the screen of the song now open.
  const ChordsScreen({super.key});

  @override
  State<ChordsScreen> createState() => _ChordsScreenState();
}

class _ChordsScreenState extends State<ChordsScreen> {
  /// Under this height the title bar shrinks: a phone lying on its side.
  static const double _short = 480;

  final SongPlayer _player = SongPlayer.instance;
  final SongAnalyser _analyser = SongAnalyser.instance;

  /// Id of the song last seen open.
  String? _shown;

  @override
  void initState() {
    super.initState();
    _player.addListener(_prepare);
    // Not at once: it tells listeners, some of which are being built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  @override
  void dispose() {
    _player.removeListener(_prepare);
    super.dispose();
  }

  /// Has the song listened to if it is another than the last, and never was.
  Future<void> _prepare() async {
    final id = _player.song?.id;
    if (id == null || id == _shown) return;
    _shown = id;
    await _analyser.load(id);
    if (!mounted || _analyser.of(_player.library[id]) != null) return;
    await _analyser.analyse(id);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_player, _analyser]),
        builder: (context, _) {
          final song = _player.song;
          final analysis = _analyser.of(song);
          final isShort = MediaQuery.sizeOf(context).height < _short;
          return Scaffold(
            appBar: AppBar(
              toolbarHeight: isShort ? 40 : null,
              titleSpacing: 0,
              title: MiniPlayer(
                player: _player,
                showsChord: false,
                onOpen: () => Navigator.pop(context),
              ),
              actions: [if (analysis != null) _LevelMenu(analyser: _analyser)],
            ),
            body: SafeArea(
              top: false,
              child: Column(
                children: [
                  Expanded(
                    child: song == null
                        ? const SizedBox.shrink()
                        : analysis == null
                            ? _Progress(analyser: _analyser, song: song)
                            : _Large(
                                player: _player,
                                song: song,
                                analysis: analysis,
                              ),
                  ),
                  ChordRow(player: _player, height: 64, showsNow: false),
                  StretchRow(player: _player),
                  SizedBox(height: 36, child: SongPositionBar(player: _player)),
                ],
              ),
            ),
          );
        },
      );
}

/// Chooses how much of the chords is shown.
class _LevelMenu extends StatelessWidget {
  const _LevelMenu({required this.analyser});

  final SongAnalyser analyser;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    String nameOf(ChordLevel level) => switch (level) {
          ChordLevel.basic => l10n.chordsBasic,
          ChordLevel.intermediate => l10n.chordsIntermediate,
          ChordLevel.advanced => l10n.chordsAdvanced,
        };
    return PopupMenuButton<ChordLevel>(
      initialValue: analyser.level,
      tooltip: l10n.chordsLevel,
      onSelected: analyser.setLevel,
      itemBuilder: (_) => [
        for (final level in ChordLevel.values)
          PopupMenuItem(value: level, child: Text(nameOf(level))),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              nameOf(analyser.level),
              style: const TextStyle(color: Colors.cyan),
            ),
            const Icon(Icons.arrow_drop_down, color: Colors.cyan),
          ],
        ),
      ),
    );
  }
}

/// The chord that sounds, as large as fits; the next, the key and the tempo.
class _Large extends StatelessWidget {
  const _Large({
    required this.player,
    required this.song,
    required this.analysis,
  });

  final SongPlayer player;
  final Song song;
  final SongAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tempo = analysis.tempo;
    final facts = [
      l10n.chordsKey(analysis.key.transposed(song.semitones).name),
      if (tempo != null) l10n.chordsTempo((tempo * song.speed).round()),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ChordsNow(
        player: player,
        builder: (context, chords) => Flex(
          // Side by side on a phone lying down, one above the other upright.
          direction: MediaQuery.orientationOf(context) == Orientation.landscape
              ? Axis.horizontal
              : Axis.vertical,
          children: [
            Expanded(
              flex: 3,
              child: Center(
                child: _name(
                  chords.now,
                  size: 200,
                  color: Colors.amber,
                  start: chords.start,
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    l10n.chordsNext,
                    style: const TextStyle(color: Colors.white70),
                  ),
                  Flexible(
                    child: _name(
                      chords.next,
                      size: 72,
                      color: Colors.white,
                      start: chords.nextStart,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      facts.join('  ·  '),
                      style: const TextStyle(color: Colors.cyan, fontSize: 16),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A chord's name, smaller when it is long; a dash for none. A touch plays
  /// from [start].
  Widget _name(
    String? name, {
    required double size,
    required Color color,
    required Duration? start,
  }) =>
      InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: start == null ? null : () => player.seek(start),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            name ?? '–',
            style: TextStyle(
              fontSize: size,
              height: 1.1,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ),
      );
}

/// What is shown until the chords are there.
class _Progress extends StatelessWidget {
  const _Progress({required this.analyser, required this.song});

  final SongAnalyser analyser;
  final Song song;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final state = analyser.stateOf(song.id);
    final message = switch (state) {
      AnalysisState.idle => null,
      AnalysisState.downloading => l10n.chordsDownloading,
      AnalysisState.listening => l10n.chordsListening,
      AnalysisState.noNetwork => l10n.stemsNoNetwork,
      AnalysisState.failed => l10n.chordsFailed,
    };
    final isWorking = state == AnalysisState.downloading ||
        state == AnalysisState.listening;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message != null) Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            if (isWorking)
              const SizedBox(
                width: 200,
                child: LinearProgressIndicator(color: Colors.amber),
              )
            else
              FilledButton.icon(
                // One song at a time.
                onPressed:
                    analyser.isBusy ? null : () => analyser.analyse(song.id),
                icon: const Icon(Icons.hearing),
                label: Text(l10n.chordsFind),
              ),
          ],
        ),
      ),
    );
  }
}
