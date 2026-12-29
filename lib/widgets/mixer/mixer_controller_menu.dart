import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/grooveforge_keyboard_plugin.dart';
import '../../services/keyboard_mixer.dart';

/// Which MIDI controller plays [part]: shows its name, and a tap offers the
/// others, for two keyboards connected together with a sound each.
class MixerControllerMenu extends StatelessWidget {
  /// Creates the menu of [part].
  const MixerControllerMenu({
    super.key,
    required this.mixer,
    required this.part,
  });

  final KeyboardMixer mixer;
  final GrooveForgeKeyboardPlugin part;

  /// Stands for any controller: a menu cannot return null as a choice.
  static const String _any = '';

  /// The known controllers, and the part's own even if it is unknown here: a
  /// scene may name one that was never connected to this device.
  Set<String> get _names => {
        ...mixer.controllers,
        if (part.mix.controller case final own?) own,
      };

  /// Gives the part to the controller chosen.
  void _choose(String name) =>
      mixer.assignController(part.id, name == _any ? null : name);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final chosen = part.mix.controller;
    final color = chosen == null ? Colors.white70 : Colors.white;
    return PopupMenuButton<String>(
      tooltip: l10n.mixerController,
      initialValue: chosen ?? _any,
      onSelected: _choose,
      itemBuilder: (_) => [
        PopupMenuItem(value: _any, child: Text(l10n.mixerControllerAny)),
        for (final name in _names)
          PopupMenuItem(value: name, child: Text(name)),
      ],
      child: Container(
        height: 26,
        margin: const EdgeInsets.fromLTRB(6, 2, 6, 2),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.cable, size: 13, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                chosen ?? l10n.mixerControllerAny,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
