import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/grooveforge_keyboard_plugin.dart';
import '../../models/keyboard_mix.dart';
import '../../services/keyboard_mixer.dart';
import '../../services/rack_state.dart';
import '../rack/grooveforge_keyboard_slot_ui.dart';
import '../virtual_piano.dart' show midiNoteName;
import 'mixer_controller_menu.dart';
import 'mixer_pan_slider.dart';
import 'mixer_sound_picker.dart';

/// A transposition with its sign ("+12", "-5").
String signedSemitones(int semitones) =>
    semitones > 0 ? '+$semitones' : '$semitones';

/// Opens the settings of the part [slotId]: its sound, its keys, its
/// transposition, and whether it plays with the others.
Future<void> showMixerPartSheet(BuildContext context, String slotId) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _MixerPartSheet(slotId: slotId),
    );

/// The sheet itself, which follows the part while a sound is picked in it.
class _MixerPartSheet extends StatelessWidget {
  const _MixerPartSheet({required this.slotId});

  final String slotId;

  @override
  Widget build(BuildContext context) {
    final rack = context.read<RackState>();
    return ListenableBuilder(
      listenable: Listenable.merge([rack, rack.mixer]),
      builder: (context, _) {
        final parts = rack.mixer.parts;
        final index = parts.indexWhere((p) => p.id == slotId);
        // Just removed, or switched to "None": nothing left to set.
        if (index == -1) return const SizedBox(height: 48);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: _PartSettings(
            rack: rack,
            part: parts[index],
            number: index + 1,
          ),
        );
      },
    );
  }
}

/// Every setting of one part, top to bottom.
class _PartSettings extends StatelessWidget {
  const _PartSettings({
    required this.rack,
    required this.part,
    required this.number,
  });

  final RackState rack;
  final GrooveForgeKeyboardPlugin part;
  final int number;

  KeyboardMixer get _mixer => rack.mixer;

  /// Applies [change] to this part's mix.
  void _update(KeyboardMix Function(KeyboardMix mix) change) =>
      _mixer.update(part.id, change);

  /// Gives this part another sound, already loaded or fetched now.
  Future<void> _changeSound(BuildContext context) async {
    final path = await chooseMixerSound(context);
    if (path != null) rack.setPluginSoundfont(part.id, path);
  }

  /// Closes the sheet and takes the part out of the rack; the project
  /// history can bring it back.
  void _remove(BuildContext context) {
    Navigator.pop(context);
    rack.removePlugin(part.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.mixerPart(number),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        GrooveForgeKeyboardSlotUI(plugin: part),
        TextButton.icon(
          onPressed: () => _changeSound(context),
          icon: const Icon(Icons.library_music_outlined),
          label: Text(l10n.mixerChangeSound),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.mixerLayer),
          subtitle: Text(l10n.mixerLayerHint),
          value: part.mix.layered,
          onChanged: (on) => _update((mix) => mix.copyWith(layered: on)),
        ),
        Row(
          children: [
            Expanded(child: Text(l10n.mixerController)),
            Flexible(child: MixerControllerMenu(mixer: _mixer, part: part)),
          ],
        ),
        Row(
          children: [
            Expanded(child: Text(l10n.mixerPan)),
            Expanded(
              child: MixerPanSlider(
                pan: part.mix.pan,
                onChanged: (pan) => _update((mix) => mix.copyWith(pan: pan)),
              ),
            ),
          ],
        ),
        _MoveRow(mixer: _mixer, slotId: part.id, place: number - 1),
        _TransposeRow(mix: part.mix, onChanged: _update),
        _KeyRangeRow(mix: part.mix, onChanged: _update),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => _remove(context),
          icon: const Icon(Icons.delete_outline),
          label: Text(l10n.mixerRemovePart),
        ),
      ],
    );
  }
}

/// The part's place in the mixer, one step at a time: the way to another page.
class _MoveRow extends StatelessWidget {
  const _MoveRow({
    required this.mixer,
    required this.slotId,
    required this.place,
  });

  final KeyboardMixer mixer;
  final String slotId;

  /// The part's place now, from 0.
  final int place;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isLast = place >= mixer.parts.length - 1;
    return Row(
      children: [
        Expanded(child: Text(l10n.mixerMove)),
        IconButton(
          tooltip: l10n.mixerMoveLeft,
          icon: const Icon(Icons.arrow_back),
          onPressed: place > 0 ? () => mixer.movePart(slotId, place - 1) : null,
        ),
        SizedBox(
          width: 40,
          child: Text(
            '${place + 1}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        IconButton(
          tooltip: l10n.mixerMoveRight,
          icon: const Icon(Icons.arrow_forward),
          onPressed: isLast ? null : () => mixer.movePart(slotId, place + 1),
        ),
      ],
    );
  }
}

/// Transposition, a semitone at a time.
class _TransposeRow extends StatelessWidget {
  const _TransposeRow({required this.mix, required this.onChanged});

  final KeyboardMix mix;
  final void Function(KeyboardMix Function(KeyboardMix mix)) onChanged;

  /// Moves the transposition by [step]; the mix keeps it within its limits.
  void _shift(int step) =>
      onChanged((mix) => mix.copyWith(transpose: mix.transpose + step));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      children: [
        Expanded(child: Text(l10n.mixerTranspose)),
        IconButton(
          tooltip: l10n.mixerTransposeDown,
          icon: const Icon(Icons.remove),
          onPressed: () => _shift(-1),
        ),
        SizedBox(
          width: 40,
          child: Text(
            signedSemitones(mix.transpose),
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        IconButton(
          tooltip: l10n.mixerTransposeUp,
          icon: const Icon(Icons.add),
          onPressed: () => _shift(1),
        ),
      ],
    );
  }
}

/// The lowest and highest keys the part answers, to split the keyboard.
class _KeyRangeRow extends StatelessWidget {
  const _KeyRangeRow({required this.mix, required this.onChanged});

  final KeyboardMix mix;
  final void Function(KeyboardMix Function(KeyboardMix mix)) onChanged;

  @override
  Widget build(BuildContext context) {
    final low = midiNoteName(mix.lowKey);
    final high = midiNoteName(mix.highKey);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(AppLocalizations.of(context)!.mixerKeys)),
            Text(
              '$low – $high',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        RangeSlider(
          values: RangeValues(mix.lowKey.toDouble(), mix.highKey.toDouble()),
          max: 127,
          divisions: 127,
          labels: RangeLabels(low, high),
          onChanged: (range) => onChanged(
            (mix) => mix.copyWith(
              lowKey: range.start.round(),
              highKey: range.end.round(),
            ),
          ),
        ),
      ],
    );
  }
}
