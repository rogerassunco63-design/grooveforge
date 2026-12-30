import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/mixer_controls.dart';

/// A strip while the hardware is being linked: one button per thing a fader,
/// knob or button of the controller can move, in place of the faders.
class MixerLearnStrip extends StatelessWidget {
  /// Creates the strip titled [title], offering [targets].
  const MixerLearnStrip({
    super.key,
    required this.controls,
    required this.title,
    required this.color,
    required this.targets,
  });

  /// What the song player offers, in two strips.
  static const List<List<MixerControl>> songTargets = [
    [
      (kind: MixerControlKind.songPlay, part: 0),
      (kind: MixerControlKind.songStop, part: 0),
      (kind: MixerControlKind.songPrevious, part: 0),
      (kind: MixerControlKind.songNext, part: 0),
    ],
    [
      (kind: MixerControlKind.songVolume, part: 0),
      (kind: MixerControlKind.songLoop, part: 0),
      (kind: MixerControlKind.songBack, part: 0),
      (kind: MixerControlKind.songForward, part: 0),
    ],
  ];

  /// What a part offers, at [part] (from 0).
  static List<MixerControl> targetsOf(int part) => [
        for (final kind in MixerControlKind.values)
          if (kind.place == ControlPlace.strip) (kind: kind, part: part),
      ];

  /// What the instrument [index] of a song that was split offers.
  static List<MixerControl> stemTargetsOf(int index) => [
        for (final kind in MixerControlKind.values)
          if (kind.place == ControlPlace.stem) (kind: kind, part: index),
      ];

  final MixerControls controls;
  final String title;
  final Color color;
  final List<MixerControl> targets;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFF1E1D26),
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              for (final target in targets)
                Expanded(
                  child: _TargetButton(controls: controls, target: target),
                ),
            ],
          ),
        ),
      );
}

/// The title bar while linking: what to do now, and the way out. [height] is
/// that of the bar it stands for, and [switcher] what changes pages.
AppBar buildLearningBar(
  BuildContext context,
  MixerControls controls, {
  double? height,
  Widget? switcher,
}) {
  final l10n = AppLocalizations.of(context)!;
  final selected = controls.selected;
  final canUnlink = selected != null && controls.ccsOf(selected).isNotEmpty;
  return AppBar(
    automaticallyImplyLeading: false,
    toolbarHeight: height,
    title: Text(
      selected == null ? l10n.mixerLearnChoose : l10n.mixerLearnMove,
      maxLines: 2,
      style: const TextStyle(fontSize: 14),
    ),
    actions: [
      if (switcher != null) switcher,
      if (canUnlink)
        IconButton(
          icon: const Icon(Icons.link_off),
          tooltip: l10n.mixerLearnClear,
          onPressed: () => controls.unlink(selected),
        ),
      TextButton(
        onPressed: () => controls.setLearning(false),
        child: Text(l10n.actionDone),
      ),
    ],
  );
}

/// One thing to link, with the control change it answers now.
class _TargetButton extends StatelessWidget {
  const _TargetButton({required this.controls, required this.target});

  final MixerControls controls;
  final MixerControl target;

  /// The name and picture of what [target] moves.
  (String, IconData) _describe(AppLocalizations l10n) => switch (target.kind) {
        MixerControlKind.volume => (l10n.mixerVolume, Icons.volume_up),
        MixerControlKind.pan => (l10n.mixerPan, Icons.tune),
        MixerControlKind.on => (l10n.mixerLayerShort, Icons.power_settings_new),
        MixerControlKind.mute => (l10n.mixerMuteShort, Icons.volume_off),
        MixerControlKind.master => (l10n.mixerVolume, Icons.volume_up),
        MixerControlKind.songPlay => (l10n.playerPlay, Icons.play_arrow),
        MixerControlKind.songStop => (l10n.playerStop, Icons.stop),
        MixerControlKind.songPrevious =>
          (l10n.playerPrevious, Icons.skip_previous),
        MixerControlKind.songNext => (l10n.playerNext, Icons.skip_next),
        MixerControlKind.songBack => (l10n.playerBack, Icons.replay_10),
        MixerControlKind.songForward => (l10n.playerForward, Icons.forward_10),
        MixerControlKind.songLoop => (l10n.playerLoop, Icons.repeat),
        MixerControlKind.songVolume ||
        MixerControlKind.stemVolume =>
          (l10n.mixerVolume, Icons.volume_up),
        MixerControlKind.stemMute => (l10n.mixerMuteShort, Icons.volume_off),
        MixerControlKind.stemSolo => (l10n.mixerSoloShort, Icons.headphones),
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final (name, icon) = _describe(l10n);
    final ccs = controls.ccsOf(target);
    final isSelected = controls.selected == target;
    final ink = isSelected ? Colors.black : Colors.white;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Semantics(
        button: true,
        selected: isSelected,
        child: Material(
          color: isSelected
              ? Colors.amber
              : ccs.isEmpty
                  ? Colors.white10
                  : Colors.teal.shade700,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => controls.select(target),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: ink),
                    Text(name, style: TextStyle(fontSize: 11, color: ink)),
                    Text(
                      ccs.isEmpty
                          ? l10n.mixerLearnNone
                          : ccs.map(l10n.mixerLearnCc).join(', '),
                      style: TextStyle(
                        fontSize: 12,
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
    );
  }
}
