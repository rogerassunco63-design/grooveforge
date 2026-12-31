import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/arranger.dart';
import '../services/audio_engine.dart';
import '../services/keyboard_mixer.dart';
import '../services/rack_state.dart';
import '../widgets/arranger/arranger_display.dart';
import '../widgets/arranger/arranger_keyboard.dart';
import '../widgets/arranger/arranger_look.dart';
import '../widgets/arranger/arranger_sections.dart';
import '../widgets/arranger/arranger_style_sheet.dart';
import '../widgets/arranger/drum_equalizer.dart';

/// What can be shown instead of the display.
enum _Panel {
  /// The levels of the band.
  levels,

  /// The drums, one by one.
  drums,
}

/// The arranger: a rhythm and its band under the player's hands, laid out as
/// on an arranger keyboard. Display with the instruments and the rhythm in the
/// middle, the buttons of the rhythm along the bottom.
class ArrangerScreen extends StatefulWidget {
  /// Creates the screen of [arranger], the app's own unless told otherwise.
  const ArrangerScreen({super.key, this.arranger, this.band});

  final Arranger? arranger;

  /// Where the band plays, the audio engine unless told otherwise.
  final BandSynth? band;

  @override
  State<ArrangerScreen> createState() => _ArrangerScreenState();
}

class _ArrangerScreenState extends State<ArrangerScreen> {
  late final Arranger _arranger = widget.arranger ?? Arranger.instance;
  late final KeyboardMixer _mixer = context.read<RackState>().mixer;

  /// What takes the place of the display, if anything.
  _Panel? _panel;

  /// Width from which the screen is laid out side by side.
  static const double _wide = 600;

  /// Under this height the title bar shrinks: a phone lying on its side.
  static const double _short = 480;

  @override
  void initState() {
    super.initState();
    _arranger.show(widget.band ?? context.read<AudioEngine>());
    _mixer.addListener(_followTranspose);
    _followTranspose();
  }

  /// Keeps the band in the key of the instruments.
  void _followTranspose() => _arranger.setTranspose(_mixer.transpose);

  @override
  void dispose() {
    _mixer.removeListener(_followTranspose);
    _arranger.hide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: size.height < _short ? 36 : null,
        titleSpacing: 0,
        title: Text(l10n.arrangerTitle),
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            _arranger,
            _mixer,
            context.read<RackState>(),
          ]),
          builder: (context, _) =>
              size.width >= _wide ? _lying(l10n) : _upright(l10n),
        ),
      ),
    );
  }

  /// On its side: the display beside its buttons.
  Widget _lying(AppLocalizations l10n) => Column(
        children: [
          Expanded(
            flex: 11,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 124, child: _column(_functions(l10n))),
                Expanded(child: _display()),
              ],
            ),
          ),
          Expanded(flex: 4, child: _keyboard()),
          Expanded(
            flex: 5,
            child: ArrangerSections(arranger: _arranger, isWide: true),
          ),
        ],
      );

  /// Upright: the buttons of the rhythm at the thumbs.
  Widget _upright(AppLocalizations l10n) => Column(
        children: [
          SizedBox(height: 48, child: _row(_functions(l10n))),
          Expanded(flex: 7, child: _display()),
          Expanded(flex: 3, child: _keyboard()),
          Expanded(
            flex: 6,
            child: ArrangerSections(arranger: _arranger, isWide: false),
          ),
        ],
      );

  static Widget _column(List<Widget> buttons) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final b in buttons) Expanded(child: b)],
      );

  static Widget _row(List<Widget> buttons) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final b in buttons) Expanded(child: b)],
      );

  Widget _display() => switch (_panel) {
        _Panel.levels => ArrangerLevels(arranger: _arranger),
        _Panel.drums => DrumEqualizer(arranger: _arranger),
        null => ArrangerDisplay(
            arranger: _arranger,
            mixer: _mixer,
            onChooseStyle: _chooseStyle,
          ),
      };

  /// Opens [panel], or closes it when it is open.
  void _toggle(_Panel panel) =>
      setState(() => _panel = _panel == panel ? null : panel);

  Widget _keyboard() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: ArrangerKeyboard(arranger: _arranger, mixer: _mixer),
      );

  void _chooseStyle() => showArrangerStyles(context, _arranger);

  /// What the display shows, and what the left hand does.
  List<Widget> _functions(AppLocalizations l10n) => [
        ArrangerButton(
          label: l10n.arrangerStyles,
          icon: Icons.queue_music,
          onPressed: _chooseStyle,
        ),
        ArrangerButton(
          label: l10n.arrangerLevels,
          icon: Icons.tune,
          isOn: _panel == _Panel.levels,
          onPressed: () => _toggle(_Panel.levels),
        ),
        ArrangerButton(
          label: l10n.arrangerDrumLevels,
          icon: Icons.equalizer,
          isOn: _panel == _Panel.drums,
          onPressed: () => _toggle(_Panel.drums),
        ),
        ArrangerButton(
          label: l10n.arrangerFollow,
          isOn: _arranger.followsLeft,
          onPressed: _arranger.toggleFollowsLeft,
        ),
        ArrangerButton(
          label: l10n.arrangerLeft,
          isOn: _arranger.leftSounds,
          color: ArrangerLook.cyan,
          onPressed: _arranger.followsLeft ? _arranger.toggleLeftSounds : null,
        ),
      ];
}
