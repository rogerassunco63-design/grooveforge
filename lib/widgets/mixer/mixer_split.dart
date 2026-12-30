import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/grooveforge_keyboard_plugin.dart';
import '../../models/keyboard_mix.dart';
import '../../services/keyboard_mixer.dart';
import '../virtual_piano.dart' show midiNoteName;

/// The two ends of a part's keys.
enum _End { low, high }

/// The first and last keys [part] answers, on its strip. A tap changes them:
/// a bass kept to the left hand, a lead to the right.
class MixerSplitButton extends StatelessWidget {
  /// Creates the button of [part].
  const MixerSplitButton({
    super.key,
    required this.mixer,
    required this.part,
    this.isSquare = false,
  });

  final KeyboardMixer mixer;
  final GrooveForgeKeyboardPlugin part;

  /// Whether it is one square button, like a strip's switches, rather than a
  /// line with one button for each end.
  final bool isSquare;

  /// Opens the choice of the keys, [end] first.
  void _open(BuildContext context, _End end) => showDialog<void>(
        context: context,
        builder: (_) => _SplitDialog(mixer: mixer, slotId: part.id, first: end),
      );

  @override
  Widget build(BuildContext context) {
    final low = midiNoteName(part.mix.shownLowKey);
    final high = midiNoteName(part.mix.shownHighKey);
    if (isSquare) return _button(context, '$low – $high', _End.low);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        height: 28,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _button(context, low, _End.low)),
            Expanded(child: _button(context, high, _End.high)),
          ],
        ),
      ),
    );
  }

  /// A button reading [text], lit when the part ignores some keys.
  Widget _button(BuildContext context, String text, _End end) => Padding(
        padding: const EdgeInsets.all(2),
        child: Tooltip(
          message: AppLocalizations.of(context)!.mixerKeys,
          child: Material(
            color: part.mix.hasFullRange ? Colors.white10 : Colors.teal.shade700,
            borderRadius: BorderRadius.circular(6),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _open(context, end),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    text,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Sets both ends, a key at a time or by playing them on the controller.
class _SplitDialog extends StatefulWidget {
  const _SplitDialog({
    required this.mixer,
    required this.slotId,
    required this.first,
  });

  final KeyboardMixer mixer;
  final String slotId;

  /// The end that the first key played sets.
  final _End first;

  @override
  State<_SplitDialog> createState() => _SplitDialogState();
}

class _SplitDialogState extends State<_SplitDialog> {
  /// The end waiting for a key, or null once both were played.
  late _End? _waiting = widget.first;

  KeyboardMixer get _mixer => widget.mixer;

  @override
  void initState() {
    super.initState();
    _mixer.onKeyPlayed = _take;
  }

  @override
  void dispose() {
    _mixer.onKeyPlayed = null;
    super.dispose();
  }

  /// Gives the key just played to the end that waits, then waits for the
  /// other end if this was the first of the two.
  void _take(int key) {
    final end = _waiting;
    if (end == null) return;
    _set(end, key);
    setState(() => _waiting = end == _End.low ? _End.high : null);
  }

  /// Moves [end] to [key].
  void _set(_End end, int key) => _mixer.update(
        widget.slotId,
        (mix) => end == _End.low ? mix.withLowKey(key) : mix.withHighKey(key),
      );

  /// Has the part answer every key again.
  void _reset() => _mixer.update(
        widget.slotId,
        (mix) => mix.copyWith(lowKey: 0, highKey: 127),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: _mixer,
      builder: (context, _) {
        final mix = _mixer.parts
                .where((p) => p.id == widget.slotId)
                .firstOrNull
                ?.mix ??
            const KeyboardMix();
        return AlertDialog(
          scrollable: true,
          title: Text(l10n.mixerSplit),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.mixerSplitHint),
              const SizedBox(height: 16),
              Wrap(
                // No spacing: the dialog sizes itself without counting it, and
                // would put the two ends on two lines where one is enough.
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  _buildEnd(l10n.mixerKeyFrom, _End.low, mix.shownLowKey),
                  _buildEnd(l10n.mixerKeyTo, _End.high, mix.shownHighKey),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: mix.hasFullRange ? null : _reset,
              child: Text(l10n.mixerSplitAll),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.actionDone),
            ),
          ],
        );
      },
    );
  }

  /// One end, now on [key]: its name between two arrows. A tap on the name
  /// waits for a key.
  Widget _buildEnd(String label, _End end, int key) {
    final l10n = AppLocalizations.of(context)!;
    final isWaiting = _waiting == end;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: l10n.mixerTransposeDown,
              icon: const Icon(Icons.remove),
              onPressed: () => _set(end, key - 1),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: isWaiting ? Colors.amber : Colors.white12,
                foregroundColor: isWaiting ? Colors.black : Colors.white,
                fixedSize: const Size(84, 48),
                padding: EdgeInsets.zero,
              ),
              onPressed: () => setState(() => _waiting = end),
              child: Text(
                midiNoteName(key),
                style: const TextStyle(fontSize: 20),
              ),
            ),
            IconButton(
              tooltip: l10n.mixerTransposeUp,
              icon: const Icon(Icons.add),
              onPressed: () => _set(end, key + 1),
            ),
          ],
        ),
      ],
    );
  }
}
