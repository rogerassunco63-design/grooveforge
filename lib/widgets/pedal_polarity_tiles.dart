import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/audio_engine.dart';
import '../services/midi_service.dart';

/// A switch per known MIDI controller that turns its sustain pedal round, for
/// one that holds the notes while it is released.
class PedalPolarityTiles extends StatelessWidget {
  /// Creates the switches.
  const PedalPolarityTiles({super.key});

  /// Turns the pedal of [name] round, and lets go of what it was holding.
  void _set(BuildContext context, String name, bool inverted) {
    context.read<MidiService>().setPedalInverted(name, inverted);
    context.read<AudioEngine>().liftPedals();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final midi = context.read<MidiService>();
    return ListenableBuilder(
      listenable: Listenable.merge([midi.controllers, midi.invertedPedals]),
      builder: (context, _) => Column(
        children: [
          for (final name in midi.controllers.value)
            SwitchListTile(
              secondary: const Icon(Icons.swap_vert, color: Colors.blue),
              title: Text(l10n.pedalInvert(name)),
              subtitle: Text(l10n.pedalInvertHint),
              value: midi.invertedPedals.value.contains(name),
              onChanged: (inverted) => _set(context, name, inverted),
            ),
        ],
      ),
    );
  }
}
