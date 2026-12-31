import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/arranger_style.dart';
import '../../services/arranger.dart';
import 'arranger_look.dart';

/// The buttons that lead the rhythm: intros, variations, fill, break, endings
/// and start. In one line on a wide screen, in three on a phone held upright.
class ArrangerSections extends StatelessWidget {
  /// Creates the buttons of [arranger].
  const ArrangerSections({
    super.key,
    required this.arranger,
    required this.isWide,
  });

  final Arranger arranger;
  final bool isWide;

  static const List<String> _numbers = ['I', 'II', 'III'];
  static const List<String> _letters = ['A', 'B', 'C', 'D'];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final intros = _group(l10n.arrangerIntro, _intros());
    final variations = _group(l10n.arrangerVariation, _variations());
    final fills = _group(l10n.arrangerPassage, _fills(l10n));
    final endings = _group(l10n.arrangerEnding, _endings());
    if (isWide) {
      return Row(
        children: [
          Expanded(flex: 6, child: intros),
          Expanded(flex: 9, child: variations),
          Expanded(flex: 5, child: fills),
          Expanded(flex: 6, child: endings),
          Expanded(flex: 7, child: _start(l10n)),
        ],
      );
    }
    return Column(
      children: [
        Expanded(child: variations),
        Expanded(
          child: Row(children: [
            Expanded(flex: 3, child: intros),
            Expanded(flex: 3, child: endings),
          ]),
        ),
        Expanded(
          child: Row(children: [
            Expanded(flex: 4, child: fills),
            Expanded(flex: 5, child: _start(l10n)),
          ]),
        ),
      ],
    );
  }

  /// A row of [buttons] under its [title].
  Widget _group(String title, List<Widget> buttons) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Column(
          children: [
            Text(
              title.toUpperCase(),
              maxLines: 1,
              style: const TextStyle(fontSize: 10, color: Colors.white70),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final b in buttons) Expanded(child: b)],
              ),
            ),
          ],
        ),
      );

  /// A button that is lit while [section] plays and edged while it waits.
  Widget _button(
    String label,
    int section,
    VoidCallback? onPressed, {
    bool isChosen = false,
  }) =>
      ArrangerButton(
        label: label,
        isOn: arranger.section == section,
        isWaiting: isChosen || arranger.waiting == section,
        // An imported style may lack a section.
        onPressed:
            arranger.isReady && arranger.has(section) ? onPressed : null,
        fontSize: 18,
      );

  List<Widget> _intros() => [
        for (final (i, name) in _numbers.indexed)
          _button(name, ArrangerSection.intro + i, () => arranger.intro(i)),
      ];

  /// The variation to come keeps its edge lit, also through its fill.
  List<Widget> _variations() => [
        for (final (i, name) in _letters.indexed)
          _button(
            name,
            ArrangerSection.main + i,
            () => arranger.variation(i),
            isChosen: arranger.main == i,
          ),
      ];

  List<Widget> _fills(AppLocalizations l10n) {
    final isFill = arranger.section >= ArrangerSection.fill &&
        arranger.section < ArrangerSection.breakBar;
    return [
      _button(
        l10n.arrangerFill,
        isFill ? arranger.section : ArrangerSection.fill + arranger.main,
        arranger.isPlaying ? arranger.fill : null,
      ),
      _button(
        l10n.arrangerBreak,
        ArrangerSection.breakBar,
        arranger.isPlaying ? arranger.breakBar : null,
      ),
    ];
  }

  List<Widget> _endings() => [
        for (final (i, name) in _numbers.indexed)
          _button(
            name,
            ArrangerSection.ending + i,
            arranger.isPlaying ? () => arranger.ending(i) : null,
          ),
      ];

  /// Start and stop, beside the start that waits for a chord.
  Widget _start(AppLocalizations l10n) => Padding(
        padding: const EdgeInsets.only(top: 10, left: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 2,
              child: ArrangerButton(
                label: l10n.arrangerSync,
                isOn: arranger.startsWithChord,
                onPressed: arranger.isReady && !arranger.isPlaying
                    ? arranger.toggleStartsWithChord
                    : null,
              ),
            ),
            Expanded(
              flex: 3,
              child: ArrangerButton(
                label: arranger.isPlaying ? l10n.arrangerStop : l10n.arrangerStart,
                icon: arranger.isPlaying ? Icons.stop : Icons.play_arrow,
                isOn: arranger.isPlaying,
                color: ArrangerLook.cyan,
                onPressed: arranger.isReady ? arranger.startStop : null,
                fontSize: 17,
              ),
            ),
          ],
        ),
      );
}
