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
      child: LayoutBuilder(
        builder: (context, constraints) {
          final icon = Icon(
            instrumentIcon(name),
            size: constraints.maxHeight < _tall ? 20 : 26,
            color: isOn ? Colors.white : Colors.white38,
          );
          final button = _switch(context, color, isOn);
          return constraints.maxHeight < _tall
              ? _flat(icon, _name(name, isOn), button)
              : _stacked(icon, _name(name, isOn), button);
        },
      ),
    );
  }

  /// Height from which the picture fits under the name.
  static const double _tall = 58;

  /// All in one line, on a phone lying on its side.
  static Widget _flat(Widget icon, Widget name, Widget button) => Row(
        children: [
          const SizedBox(width: 6),
          icon,
          const SizedBox(width: 6),
          Expanded(child: name),
          button,
        ],
      );

  /// The name above the picture and the switch.
  static Widget _stacked(Widget icon, Widget name, Widget button) => Stack(
        children: [
          Positioned(left: 8, bottom: 6, child: icon),
          Positioned(left: 8, right: 8, top: 5, child: name),
          Positioned(right: 0, bottom: 0, child: button),
        ],
      );

  static Widget _name(String name, bool isOn) => Text(
        name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12.5,
          height: 1.1,
          fontWeight: FontWeight.bold,
          color: isOn ? Colors.white : Colors.white60,
        ),
      );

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
