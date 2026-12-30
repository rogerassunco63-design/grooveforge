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

  /// What a part offers, at [part] (from 0).
  static List<MixerControl> targetsOf(int part) => [
        for (final kind in MixerControlKind.values)
          if (kind != MixerControlKind.master) (kind: kind, part: part),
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
