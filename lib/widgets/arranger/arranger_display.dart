import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/arranger_style.dart';
import '../../services/arranger.dart';
import '../../services/keyboard_mixer.dart';
import 'arranger_look.dart';
import 'arranger_sounds.dart';

/// The screen in the middle of the arranger: the four instruments of the right
/// hand, the rhythm, the chord heard, the beat, and the tempo, transposition
/// and split with their buttons.
class ArrangerDisplay extends StatelessWidget {
  /// Creates the display of [arranger], which plays along with [mixer].
  const ArrangerDisplay({
    super.key,
    required this.arranger,
    required this.mixer,
    required this.onChooseStyle,
  });

  final Arranger arranger;
  final KeyboardMixer mixer;

  /// Opens the list of rhythms.
  final VoidCallback onChooseStyle;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 2),
        decoration: BoxDecoration(
          color: ArrangerLook.screen,
          border: Border.all(color: ArrangerLook.cyan.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Expanded(flex: 11, child: ArrangerSounds(mixer: mixer)),
            const SizedBox(height: 4),
            Expanded(
              flex: 9,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 3, child: _style()),
                  const SizedBox(width: 6),
                  Expanded(flex: 2, child: _chord(context)),
                ],
              ),
            ),
            const SizedBox(height: 5),
            _beats(),
            const SizedBox(height: 3),
            _settings(context),
          ],
        ),
      );

  /// The rhythm, on a band of its own colour, which opens the list.
  Widget _style() {
    final style = arranger.style;
    return Material(
      color: const Color(0xFFB8651B),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onChooseStyle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              const Icon(Icons.queue_music, size: 22),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  style?.name ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    height: 1.1,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (style != null)
                Text('${style.beats}/${style.beatUnit}',
                    style: const TextStyle(fontSize: 13)),
              const Icon(Icons.expand_more),
            ],
          ),
        ),
      ),
    );
  }

  /// The chord followed, in large, or what to do to get one.
  Widget _chord(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final chord = arranger.chord;
    if (!arranger.isReady) {
      return Center(
        child: Text(l10n.arrangerLoading, textAlign: TextAlign.center),
      );
    }
    if (chord == null) {
      return Center(
        child: Text(
          l10n.arrangerNoChord(_keyName(arranger.split)),
          textAlign: TextAlign.center,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontSize: 13, height: 1.1, color: Colors.white70),
        ),
      );
    }
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          chord.name,
          style: const TextStyle(
            fontSize: 56,
            fontWeight: FontWeight.bold,
            color: ArrangerLook.amber,
          ),
        ),
      ),
    );
  }

  /// A lamp per beat of the bar: the first is amber.
  Widget _beats() {
    final count = arranger.style?.beats ?? 4;
    return Row(
      children: [
        for (var i = 0; i < count; i++)
          Expanded(
            child: Container(
              height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: _lamp(i),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
      ],
    );
  }

  Color _lamp(int index) {
    if (!arranger.isPlaying || arranger.beat != index) return Colors.white12;
    return index == 0 ? ArrangerLook.amber : ArrangerLook.cyan;
  }

  /// Tempo, transposition and split.
  Widget _settings(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final transpose = mixer.transpose;
    return Row(
      children: [
        Expanded(
          child: _Stepper(
            // Its number is the tap button.
            name: '${l10n.arrangerTempo} · ${l10n.arrangerTap}',
            value: '${arranger.tempo.round()}',
            onChanged: (step) => arranger.setTempo(arranger.tempo + step),
            onTapValue: () => arranger.tap(DateTime.now()),
          ),
        ),
        Expanded(
          child: _Stepper(
            name: l10n.arrangerTranspose,
            value: transpose > 0 ? '+$transpose' : '$transpose',
            onChanged: (step) => mixer.transpose = transpose + step,
            onTapValue: () => mixer.transpose = 0,
          ),
        ),
        Expanded(
          child: _Stepper(
            name: l10n.arrangerSplit,
            value: _keyName(arranger.split),
            onChanged: (step) => arranger.setSplit(arranger.split + step),
          ),
        ),
      ],
    );
  }

  static const List<String> _names = [
    'C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B', //
  ];

  /// The name of MIDI [key], middle C being C4 as elsewhere in the mixer.
  static String _keyName(int key) => '${_names[key % 12]}${key ~/ 12 - 1}';
}

/// A value between two buttons that change it by one.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.name,
    required this.value,
    required this.onChanged,
    this.onTapValue,
  });

  final String name;
  final String value;

  /// Told -1 or 1.
  final ValueChanged<int> onChanged;

  /// What a touch on the value itself does.
  final VoidCallback? onTapValue;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
          Row(
            children: [
              _arrow(Icons.remove, -1),
              Expanded(
                child: InkWell(
                  onTapDown: onTapValue == null ? null : (_) => onTapValue!(),
                  onTap: onTapValue == null ? null : () {},
                  child: SizedBox(
                    height: 38,
                    child: Center(
                      child: FittedBox(
                        child: Text(
                          value,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: ArrangerLook.cyan,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _arrow(Icons.add, 1),
            ],
          ),
        ],
      );

  Widget _arrow(IconData icon, int step) => InkResponse(
        onTap: () => onChanged(step),
        radius: 22,
        child: SizedBox(width: 32, height: 38, child: Icon(icon, size: 20)),
      );
}

/// The levels of the band, one slider per part.
class ArrangerLevels extends StatelessWidget {
  /// Creates the levels of [arranger].
  const ArrangerLevels({super.key, required this.arranger});

  final Arranger arranger;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: ArrangerLook.screen,
          border: Border.all(color: ArrangerLook.cyan.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: _columns(AppLocalizations.of(context)!)),
      );

  /// More levels than fit in one column with room for a finger go in two.
  static const int _columnSize = 5;

  List<Widget> _columns(AppLocalizations l10n) {
    final parts = arranger.style?.parts ?? const [];
    final size = parts.length > _columnSize ? (parts.length + 1) ~/ 2 : 5;
    return [
      for (var from = 0; from < parts.length; from += size)
        Expanded(
          child: Column(
            children: [
              for (final part in parts.skip(from).take(size))
                Expanded(child: _level(l10n, part)),
            ],
          ),
        ),
    ];
  }

  /// The name of [part], which silences it, and its slider.
  Widget _level(AppLocalizations l10n, ArrangerPart part) {
    final isMuted = arranger.isMuted(part);
    return Row(
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          icon: Icon(isMuted ? Icons.volume_off : Icons.volume_up, size: 20),
          color: isMuted ? Colors.white38 : ArrangerLook.amber,
          tooltip: l10n.mixerMute,
          onPressed: () => arranger.toggleMute(part),
        ),
        SizedBox(
          width: 82,
          child: Text(
            arranger.style?.partNames[part] ?? _name(l10n, part),
            maxLines: 2,
            style: const TextStyle(fontSize: 12.5, height: 1.1),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Expanded(
          child: Slider(
            value: arranger.volumeOf(part).toDouble(),
            max: Arranger.maxVolume.toDouble(),
            activeColor: isMuted ? Colors.white38 : ArrangerLook.cyan,
            onChanged: (value) => arranger.setVolume(part, value.round()),
          ),
        ),
      ],
    );
  }

  static String _name(AppLocalizations l10n, ArrangerPart part) =>
      switch (part) {
        ArrangerPart.drums => l10n.arrangerDrums,
        ArrangerPart.bass => l10n.arrangerBass,
        ArrangerPart.chords => l10n.arrangerChords,
        ArrangerPart.picking => l10n.arrangerPicking,
        ArrangerPart.pad => l10n.arrangerPad,
        ArrangerPart.percussion => l10n.arrangerPercussion,
        ArrangerPart.extra => l10n.arrangerExtra,
        ArrangerPart.extra2 => l10n.arrangerExtra2,
      };
}
