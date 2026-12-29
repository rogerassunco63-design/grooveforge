import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/keyboard_mixer.dart';
import '../services/rack_state.dart';
import '../widgets/mixer/mixer_part_sheet.dart';
import '../widgets/mixer/mixer_strip.dart';

/// The mixer: every keyboard of the rack as a strip with a fader, to balance
/// sounds that play together and switch between them on stage.
///
/// Opened over the rack, which goes on taking notes underneath. On a phone it
/// lies on its side, even with the system's rotation locked: six strips side
/// by side are what a mixer looks like.
class MixerScreen extends StatefulWidget {
  /// Creates the mixer of the rack found in the providers.
  const MixerScreen({super.key});

  @override
  State<MixerScreen> createState() => _MixerScreenState();
}

class _MixerScreenState extends State<MixerScreen> {
  /// Under this width, measured on the short side, a screen is a phone's.
  static const double _phoneSide = 600;

  /// Whether the screen was turned, and must be given back on the way out.
  bool _turned = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs again when the screen has turned: once is enough.
    if (_turned || MediaQuery.sizeOf(context).shortestSide >= _phoneSide) return;
    _turned = true;
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  @override
  void dispose() {
    // An empty list hands the choice back to the system.
    if (_turned) SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  /// Under this height the title bar shrinks: a phone lying on its side.
  static const double _shortHeight = 480;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final rack = context.read<RackState>();
    final short = MediaQuery.sizeOf(context).height < _shortHeight;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: short ? 40 : null,
        title: Text(l10n.mixerTitle),
      ),
      body: SafeArea(
        top: false,
        // The rack for parts added, removed or given another sound; the mixer
        // for the faders themselves.
        child: ListenableBuilder(
          listenable: Listenable.merge([rack, rack.mixer]),
          builder: (context, _) => _MixerGrid(mixer: rack.mixer),
        ),
      ),
    );
  }
}

/// Lays the strips out so that six fit on one screen: side by side on a wide
/// one, in two rows of three on a phone held upright.
class _MixerGrid extends StatelessWidget {
  const _MixerGrid({required this.mixer});

  final KeyboardMixer mixer;

  /// Least height at which a strip's fader can still be set precisely.
  static const double _minStripHeight = 230;

  /// Width from which six strips fit side by side.
  static const double _wide = 600;

  /// Space around each strip.
  static const double _gap = 4;

  @override
  Widget build(BuildContext context) {
    final parts = mixer.parts;
    final strips = <Widget>[
      for (final (index, part) in parts.indexed)
        MixerStrip(
          key: ValueKey(part.id),
          mixer: mixer,
          part: part,
          number: index + 1,
        ),
      if (mixer.canAddPart) _AddPartTile(mixer: mixer, isFirst: parts.isEmpty),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _wide;
        final columns = wide ? KeyboardMixer.partCount : 3;
        final visibleRows = wide ? 1 : 2;
        final height = max(
          _minStripHeight,
          (constraints.maxHeight - _gap * 2) / visibleRows,
        );
        final width = (constraints.maxWidth - _gap * 2) / columns;
        // Scrolls only when a rack holds more keyboards than fit.
        return SingleChildScrollView(
          padding: const EdgeInsets.all(_gap),
          child: Wrap(
            children: [
              for (final strip in strips)
                SizedBox(
                  width: width,
                  height: height,
                  child: Padding(
                    padding: const EdgeInsets.all(_gap),
                    child: strip,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The empty strip that adds a part and lets the player pick its sound.
class _AddPartTile extends StatelessWidget {
  const _AddPartTile({required this.mixer, required this.isFirst});

  final KeyboardMixer mixer;

  /// Whether the mixer is empty, which deserves a word of explanation.
  final bool isFirst;

  /// Adds the part, then opens its settings: it starts on the first sound,
  /// which is rarely the one wanted.
  void _add(BuildContext context) {
    final part = mixer.addPart();
    if (part == null) return;
    showMixerPartSheet(context, part.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return OutlinedButton(
      onPressed: () => _add(context),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.all(8),
        side: const BorderSide(color: Colors.white24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.add, size: 32),
          const SizedBox(height: 8),
          Text(
            isFirst ? l10n.mixerEmpty : l10n.mixerAddPart,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
