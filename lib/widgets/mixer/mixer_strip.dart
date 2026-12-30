import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:grooveforge_plugin_ui/grooveforge_plugin_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/grooveforge_keyboard_plugin.dart';
import '../../models/keyboard_mix.dart';
import '../../services/audio_engine.dart';
import '../../services/keyboard_mixer.dart';
import 'mixer_controller_menu.dart';
import 'mixer_pan_slider.dart';
import 'mixer_part_sheet.dart';
import 'mixer_split.dart';

/// The colour of each part, repeated past the sixth, so a glance finds the
/// right strip on stage.
const List<Color> _partColors = [
  Color(0xFFFFB74D),
  Color(0xFF4DD0E1),
  Color(0xFFBA9CFF),
  Color(0xFF81C784),
  Color(0xFFFF8A80),
  Color(0xFF90A4FF),
];

/// The colour of part [number], counted from 1.
Color partColor(int number) => _partColors[(number - 1) % _partColors.length];

/// What to call [part]: the name the player gave it, or else its sound's.
String mixerPartName(AudioEngine engine, GrooveForgeKeyboardPlugin part) {
  final channel = part.midiChannel - 1;
  final program = engine.playablePatch(channel).program;
  return part.customName ??
      engine.programNamesForChannel(channel)[program] ??
      part.displayName;
}

/// One part of the mixer: its sound, its switches, its pan and its fader.
///
/// What is set once and left alone (the sound, the key range, transposition)
/// is a tap away on the name, which keeps the fader long.
class MixerStrip extends StatelessWidget {
  /// Creates the strip of [part], shown as number [number].
  const MixerStrip({
    super.key,
    required this.mixer,
    required this.part,
    required this.number,
  });

  final KeyboardMixer mixer;
  final GrooveForgeKeyboardPlugin part;
  final int number;

  /// Whether there is a choice of controllers to show: with one keyboard it
  /// would only take room from the fader.
  bool get _hasControllerChoice =>
      mixer.controllers.length > 1 || part.mix.controller != null;

  /// Under this height, the switches stand beside the fader rather than over
  /// it: on a phone lying on its side they would leave it no room.
  static const double _shortHeight = 420;

  /// Least width in which switches and fader fit side by side.
  static const double _besideWidth = 108;

  @override
  Widget build(BuildContext context) {
    final color = partColor(number);
    final resting = mixer.isResting(part);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: resting ? const Color(0xFF17161D) : const Color(0xFF1E1D26),
        border: Border.all(color: color.withValues(alpha: resting ? 0.15 : 0.6)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final beside = constraints.maxHeight < _shortHeight &&
              constraints.maxWidth >= _besideWidth;
          return Column(
            children: [
              Opacity(
                opacity: resting ? 0.45 : 1,
                child: _buildHandle(color),
              ),
              _LoadingBar(channel: part.midiChannel - 1, color: color),
              if (beside)
                Expanded(child: _buildBeside(color))
              else
                ..._buildStacked(color),
            ],
          );
        },
      ),
    );
  }

  /// The header, which moves the strip when held down and dragged.
  Widget _buildHandle(Color color) {
    final header = _StripHeader(part: part, number: number, color: color);
    return LayoutBuilder(
      builder: (context, constraints) => LongPressDraggable<String>(
        data: part.id,
        feedback: SizedBox(
          width: constraints.maxWidth,
          child: Material(elevation: 8, child: header),
        ),
        childWhenDragging: Opacity(opacity: 0.3, child: header),
        child: header,
      ),
    );
  }

  /// Everything over the fader, on a tall strip.
  List<Widget> _buildStacked(Color color) => [
        if (part.mix.transpose != 0) _TransposeSummary(mix: part.mix),
        MixerSplitButton(mixer: mixer, part: part),
        if (_hasControllerChoice) MixerControllerMenu(mixer: mixer, part: part),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              for (final kind in _SwitchKind.values)
                Expanded(child: _switch(color, kind)),
            ],
          ),
        ),
        MixerPanSlider(
          pan: part.mix.pan,
          onChanged: (pan) =>
              mixer.update(part.id, (mix) => mix.copyWith(pan: pan)),
        ),
        Expanded(child: _StripFader(mixer: mixer, part: part)),
      ];

  /// The switches in a column next to a fader as tall as the strip. Pan, set
  /// once and left alone, is in the part's settings.
  Widget _buildBeside(Color color) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 0, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _switch(color, _SwitchKind.mute)),
                  Expanded(child: _switch(color, _SwitchKind.solo)),
                  Expanded(
                    child: MixerSplitButton(
                      mixer: mixer,
                      part: part,
                      isSquare: true,
                    ),
                  ),
                  if (_hasControllerChoice)
                    Expanded(
                      child: MixerControllerMenu(
                        mixer: mixer,
                        part: part,
                        isSquare: true,
                      ),
                    ),
                  if (part.mix.transpose != 0) _TransposeSummary(mix: part.mix),
                  // Last, at the edge: the one touched while playing.
                  Expanded(child: _switch(color, _SwitchKind.on)),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 64,
            child: _StripFader(mixer: mixer, part: part, scale: 1.5),
          ),
        ],
      );

  /// The part's switch for [kind].
  Widget _switch(Color color, _SwitchKind kind) =>
      _PartSwitch(mixer: mixer, part: part, color: color, kind: kind);
}

/// A thin moving line while the part's sound loads, and the same room without
/// it otherwise, so that nothing jumps.
class _LoadingBar extends StatelessWidget {
  const _LoadingBar({required this.channel, required this.color});

  /// The part's MIDI channel, from 0.
  final int channel;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 2,
        child: ValueListenableBuilder<Set<int>>(
          valueListenable: context.read<AudioEngine>().loadingChannels,
          builder: (context, loading, _) => loading.contains(channel)
              ? LinearProgressIndicator(
                  color: color,
                  backgroundColor: Colors.transparent,
                )
              : const SizedBox.shrink(),
        ),
      );
}

/// The part's number and sound, lit while it plays. A tap opens its settings.
class _StripHeader extends StatelessWidget {
  const _StripHeader({
    required this.part,
    required this.number,
    required this.color,
  });

  final GrooveForgeKeyboardPlugin part;
  final int number;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final engine = context.read<AudioEngine>();
    return ListenableBuilder(
      listenable: engine.activeNotesRevision,
      builder: (context, _) {
        final playing =
            engine.channels[part.midiChannel - 1].activeNotes.value.isNotEmpty;
        return Material(
          color: color.withValues(alpha: playing ? 0.55 : 0.18),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(7)),
          child: InkWell(
            onTap: () => showMixerPartSheet(context, part.id),
            child: Container(
              height: 46,
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              alignment: Alignment.center,
              child: Text(
                '$number · ${mixerPartName(engine, part)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A reminder that the part is transposed: it would otherwise sound wrong for
/// no visible reason.
class _TransposeSummary extends StatelessWidget {
  const _TransposeSummary({required this.mix});

  final KeyboardMix mix;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 16,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            signedSemitones(mix.transpose),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ),
      );
}

/// What a switch of a strip does.
enum _SwitchKind { mute, solo, on }

/// One of a part's switches.
class _PartSwitch extends StatelessWidget {
  const _PartSwitch({
    required this.mixer,
    required this.part,
    required this.color,
    required this.kind,
  });

  final KeyboardMixer mixer;
  final GrooveForgeKeyboardPlugin part;

  /// The part's colour, which lights its "on" switch.
  final Color color;
  final _SwitchKind kind;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final mix = part.mix;
    return switch (kind) {
      _SwitchKind.mute => StripSwitch(
          tooltip: l10n.mixerMute,
          label: l10n.mixerMuteShort,
          icon: mix.muted ? Icons.volume_off : Icons.volume_up,
          isOn: mix.muted,
          color: Colors.redAccent,
          onTap: () =>
              mixer.update(part.id, (m) => m.copyWith(muted: !m.muted)),
        ),
      _SwitchKind.solo => StripSwitch(
          tooltip: l10n.mixerSolo,
          label: l10n.mixerSoloShort,
          icon: Icons.headphones,
          isOn: mix.solo,
          color: Colors.amber,
          onTap: () => mixer.update(part.id, (m) => m.copyWith(solo: !m.solo)),
        ),
      _SwitchKind.on => StripSwitch(
          tooltip: l10n.mixerLayer,
          label: l10n.mixerLayerShort,
          icon: Icons.power_settings_new,
          isOn: mix.layered,
          color: color,
          onTap: () =>
              mixer.update(part.id, (m) => m.copyWith(layered: !m.layered)),
        ),
    };
  }
}

/// One square switch, filled with its colour when on.
class StripSwitch extends StatelessWidget {
  /// Creates a switch.
  const StripSwitch({
    super.key,
    required this.tooltip,
    required this.label,
    required this.icon,
    required this.isOn,
    required this.color,
    required this.onTap,
  });

  final String tooltip;

  /// The word under the icon: what a switch does must be read, not guessed.
  final String label;
  final IconData icon;
  final bool isOn;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = isOn ? Colors.black : Colors.white70;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          toggled: isOn,
          child: Material(
            color: isOn ? color : Colors.white10,
            borderRadius: BorderRadius.circular(6),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: onTap,
              // At least this tall, and more where there is room.
              child: SizedBox(
                height: 36,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    children: [
                      Icon(icon, size: 17, color: ink),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 9,
                          height: 1.2,
                          fontWeight: FontWeight.bold,
                          color: ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The level fader, as long as the strip allows, dimmed while the part is
/// silenced by its mute or by another part's solo.
class _StripFader extends StatelessWidget {
  const _StripFader({
    required this.mixer,
    required this.part,
    this.scale = 1,
  });

  final KeyboardMixer mixer;
  final GrooveForgeKeyboardPlugin part;

  /// How much larger than usual the fader is drawn.
  final double scale;

  /// Height the fader's number takes under its track.
  static const double _labelHeight = 28;

  /// Sets the level. The fader works in fractions, MIDI in whole steps.
  void _setVolume(double value) => mixer.update(
        part.id,
        (mix) => mix.copyWith(volume: value.round()),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => Center(
          child: Opacity(
            opacity: mixer.isResting(part) ? 0.4 : 1,
            child: GFFader(
              value: part.mix.volume.toDouble(),
              min: 0,
              max: 127,
              // A double tap brings the level back to where it started.
              origin: KeyboardMix.defaultVolume / 127,
              label: '${part.mix.volume}',
              scale: scale,
              height: max(40, constraints.maxHeight - _labelHeight),
              onChanged: _setVolume,
            ),
          ),
        ),
      );
}
