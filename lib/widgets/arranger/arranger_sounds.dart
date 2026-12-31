import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/grooveforge_keyboard_plugin.dart';
import '../../services/audio_engine.dart';
import '../../services/keyboard_mixer.dart';
import '../mixer/mixer_strip.dart' show mixerPartName, partColor;
import 'instrument_bank.dart';

/// The four instruments of the right hand, side by side: a touch opens the
/// bank to choose another, the switch in the corner turns one on or off. They
/// are the first four parts of the mixer.
class ArrangerSounds extends StatelessWidget {
  /// Creates the cards of [mixer].
  const ArrangerSounds({super.key, required this.mixer});

  final KeyboardMixer mixer;

  /// How many are shown.
  static const int count = 4;

  @override
  Widget build(BuildContext context) {
    final parts = mixer.parts.take(count).toList();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < count; i++)
          Expanded(
            child: i < parts.length
                ? _SoundCard(mixer: mixer, part: parts[i], number: i + 1)
                : _EmptyCard(mixer: mixer),
          ),
      ],
    );
  }
}

/// The frame of a card.
Widget _frame({
  required Color color,
  required bool isOn,
  required VoidCallback onTap,
  required Widget child,
}) =>
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: isOn ? color : Colors.white24),
        ),
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                color.withValues(alpha: isOn ? 0.55 : 0.12),
                color.withValues(alpha: isOn ? 0.18 : 0.04),
              ],
            ),
          ),
          child: InkWell(onTap: onTap, child: child),
        ),
      ),
    );

/// An instrument.
class _SoundCard extends StatelessWidget {
  const _SoundCard({
    required this.mixer,
    required this.part,
    required this.number,
  });

  final KeyboardMixer mixer;
  final GrooveForgeKeyboardPlugin part;
  final int number;

  @override
  Widget build(BuildContext context) {
    final name = mixerPartName(context.read<AudioEngine>(), part);
    final isOn = part.mix.layered;
    final color = partColor(number);
    return _frame(
      color: color,
      isOn: isOn,
      onTap: () => showInstrumentBank(context, mixer, part.id),
      child: Stack(
        children: [
          Positioned(
            left: 8,
            bottom: 4,
            child: Icon(
              instrumentIcon(name),
              size: 26,
              color: isOn ? Colors.white : Colors.white38,
            ),
          ),
          Positioned(
            left: 8,
            right: 8,
            top: 5,
            child: Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.1,
                fontWeight: FontWeight.bold,
                color: isOn ? Colors.white : Colors.white60,
              ),
            ),
          ),
          Positioned(right: 0, bottom: 0, child: _switch(context, color, isOn)),
        ],
      ),
    );
  }

  /// Turns the instrument on or off, as its switch in the mixer does.
  Widget _switch(BuildContext context, Color color, bool isOn) => InkResponse(
        radius: 24,
        onTap: () => mixer.update(
            part.id, (mix) => mix.copyWith(layered: !mix.layered)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 6),
          child: Icon(
            Icons.power_settings_new,
            key: ValueKey('sound-switch-$number'),
            size: 22,
            color: isOn ? color : Colors.white38,
          ),
        ),
      );
}

/// A free place, which takes an instrument from the bank.
class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.mixer});

  final KeyboardMixer mixer;

  @override
  Widget build(BuildContext context) => _frame(
        color: Colors.white,
        isOn: false,
        onTap: () => showInstrumentBank(context, mixer, null),
        child: Center(
          child: Icon(
            Icons.add,
            color: Colors.white54,
            semanticLabel: AppLocalizations.of(context)!.arrangerBank,
          ),
        ),
      );
}
