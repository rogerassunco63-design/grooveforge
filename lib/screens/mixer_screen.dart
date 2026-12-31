import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/arranger.dart';
import '../services/audio_engine.dart';
import '../services/keyboard_mixer.dart';
import '../services/mixer_controls.dart';
import '../services/mixer_preferences.dart';
import '../services/rack_state.dart';
import '../services/song_player.dart';
import '../widgets/mixer/mixer_learn_strip.dart';
import '../widgets/mixer/mixer_master_strip.dart';
import '../widgets/mixer/mixer_page_switch.dart';
import '../widgets/mixer/mixer_sound_picker.dart';
import '../widgets/mixer/mixer_strip.dart';
import '../widgets/player/mini_player.dart';
import 'arranger_screen.dart';
import 'mixer_scenes_screen.dart';
import 'player_screen.dart';
import 'preferences_screen.dart';

/// The mixer: every keyboard of the rack as a strip with a fader, to balance
/// sounds that play together and switch between them on stage.
///
/// Opened over the rack, which goes on taking notes underneath.
class MixerScreen extends StatefulWidget {
  /// Creates the mixer of the rack found in the providers.
  const MixerScreen({super.key});

  @override
  State<MixerScreen> createState() => _MixerScreenState();
}

class _MixerScreenState extends State<MixerScreen> {
  /// Under this width, measured on the short side, a screen is a phone's.
  static const double _phoneSide = 600;

  /// Whether this is a phone, whose mixer is held one way. Null until the
  /// first layout. A tablet or a window is left as it is.
  bool? _isPhone;

  final PageController _pages = PageController();

  /// The page of strips shown, from 0.
  int _page = 0;

  /// What was last selected to be linked, to follow it to its page once.
  MixerControl? _followed;

  late final KeyboardMixer _mixer = context.read<RackState>().mixer;

  SongPlayer get _player => SongPlayer.instance;

  MixerPreferences get _preferences => MixerPreferences.instance;

  @override
  void initState() {
    super.initState();
    _mixer.controls.addListener(_followSelection);
    if (_player.isSupported) _player.load();
  }

  /// Turns to the page of the strip now waiting for a control: linking moves
  /// from one strip to the next by itself.
  void _followSelection() {
    final selected = _mixer.controls.selected;
    if (selected == _followed) return;
    _followed = selected;
    if (selected == null || selected.kind.place != ControlPlace.strip) return;
    final page = selected.part ~/ KeyboardMixer.pageSize;
    if (page != _page) _turnTo(page);
  }

  /// Slides to [page].
  void _turnTo(int page) => _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs again when the screen has turned: once is enough.
    if (_isPhone != null) return;
    _isPhone = MediaQuery.sizeOf(context).shortestSide < _phoneSide;
    if (!_isPhone!) return;
    _preferences.addListener(_turnScreen);
    _preferences.load();
  }

  /// Holds the screen the way the player chose, even with the system's
  /// rotation locked.
  void _turnScreen() => SystemChrome.setPreferredOrientations(
        _preferences.landscape
            ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
            : [DeviceOrientation.portraitUp],
      );

  @override
  void dispose() {
    _mixer.controls
      ..removeListener(_followSelection)
      ..setLearning(false);
    _pages.dispose();
    if (_isPhone ?? false) {
      _preferences.removeListener(_turnScreen);
      // An empty list hands the choice back to the system.
      SystemChrome.setPreferredOrientations([]);
    }
    super.dispose();
  }

  /// Opens the wall of scenes over the mixer.
  void _openScenes() => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const MixerScenesScreen()),
      );

  /// Opens the song player over the mixer.
  void _openPlayer() => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const PlayerScreen()),
      );

  /// Opens the arranger over the mixer.
  void _openArranger() => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const ArrangerScreen()),
      );

  /// Opens the song that plays over the mixer.
  void _openSong() => PlayerScreen.openSong(context);

  /// Opens the app's preferences over the mixer.
  void _openPreferences() => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const PreferencesScreen()),
      );

  /// Under this height the title bar shrinks: a phone lying on its side.
  static const double _shortHeight = 480;

  /// Width from which the page switch fits in the title bar.
  static const double _wideBar = 600;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        // The rack for parts added, removed or given another sound; the mixer
        // for the faders themselves; the links while they are made.
        listenable: Listenable.merge([
          context.read<RackState>(),
          _mixer,
          _mixer.controls,
          _player,
        ]),
        builder: (context, _) => _buildScreen(context),
      );

  /// The whole screen, as the mixer is now.
  Widget _buildScreen(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final strips = _strips(context);
    final pageCount = max(1, (strips.length / KeyboardMixer.pageSize).ceil());
    final switcher = pageCount == 1
        ? null
        : MixerPageSwitch(
            page: min(_page, pageCount - 1),
            count: pageCount,
            onChanged: _turnTo,
          );
    final isWide = size.width >= _wideBar;
    return Scaffold(
      appBar: _mixer.controls.isLearning
          ? buildLearningBar(
              context,
              _mixer.controls,
              height: _barHeight(size),
              switcher: isWide ? switcher : null,
            )
          : _bar(context, size, isWide ? switcher : null),
      body: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: Column(
                children: [
                  Expanded(child: _buildPages(strips, pageCount)),
                  if (!isWide && switcher != null) switcher,
                  if (!isWide && _player.song != null)
                    MiniPlayer(player: _player, onOpen: _openSong),
                ],
              ),
            ),
            _master(context),
          ],
        ),
      ),
    );
  }

  /// The pages of strips, side by side: a finger slides from one to another.
  Widget _buildPages(List<Widget> strips, int pageCount) => PageView.builder(
        controller: _pages,
        itemCount: pageCount,
        onPageChanged: (page) => setState(() => _page = page),
        itemBuilder: (_, page) => _MixerGrid(
          strips: strips
              .skip(page * KeyboardMixer.pageSize)
              .take(KeyboardMixer.pageSize)
              .toList(),
        ),
      );

  /// Every strip, the one that adds a part last.
  List<Widget> _strips(BuildContext context) {
    final parts = _mixer.parts;
    final isLearning = _mixer.controls.isLearning;
    final engine = context.read<AudioEngine>();
    return [
      for (final (index, part) in parts.indexed)
        if (isLearning)
          MixerLearnStrip(
            controls: _mixer.controls,
            title: '${index + 1} · ${mixerPartName(engine, part)}',
            color: partColor(index + 1),
            targets: MixerLearnStrip.targetsOf(index),
          )
        else
          _StripPlace(
            key: ValueKey(part.id),
            onDropped: (slotId) => _mixer.movePart(slotId, index),
            child: MixerStrip(mixer: _mixer, part: part, number: index + 1),
          ),
      if (_mixer.canAddPart && !isLearning) _AddPartTile(isFirst: parts.isEmpty),
    ];
  }

  /// The master fader, or its link while learning.
  Widget _master(BuildContext context) {
    if (!_mixer.controls.isLearning) return const MixerMasterStrip();
    return Container(
      width: MixerMasterStrip.width,
      margin: const EdgeInsets.fromLTRB(0, 8, 8, 8),
      child: MixerLearnStrip(
        controls: _mixer.controls,
        title: AppLocalizations.of(context)!.mixerMaster,
        color: Colors.white70,
        targets: const [MixerControls.master],
      ),
    );
  }

  /// Width from which the buttons of the title bar have their name beside.
  static const double _namedButtons = 600;

  /// A button of the title bar, with its [name] where there is room.
  Widget _barButton(
    Size size,
    IconData icon,
    String name,
    VoidCallback onPressed,
  ) =>
      size.width >= _namedButtons
          ? TextButton.icon(
              onPressed: onPressed,
              icon: Icon(icon),
              label: Text(name),
            )
          : IconButton(onPressed: onPressed, icon: Icon(icon), tooltip: name);

  /// Height of the title bar, or null for the usual one.
  double? _barHeight(Size size) => size.height < _shortHeight ? 40 : null;

  /// The title bar, with [switcher] when the pages are changed there.
  AppBar _bar(BuildContext context, Size size, Widget? switcher) {
    final l10n = AppLocalizations.of(context)!;
    return AppBar(
      toolbarHeight: _barHeight(size),
      titleSpacing: 0,
      // The song playing takes the place of the title, where there is room:
      // a bar of its own would take height from the faders.
      title: size.width >= _wideBar && _player.song != null
          ? MiniPlayer(player: _player, onOpen: _openSong)
          : Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(l10n.mixerTitle),
            ),
      actions: [
        if (switcher != null) switcher,
        if (Arranger.instance.isSupported)
          _barButton(size, Icons.piano, l10n.arrangerTitle, _openArranger),
        if (_player.isSupported)
          _barButton(size, Icons.music_note, l10n.playerButton, _openPlayer),
        _barButton(size, Icons.grid_view, l10n.mixerScenes, _openScenes),
        IconButton(
          icon: const Icon(Icons.settings_input_component),
          tooltip: l10n.mixerLearn,
          onPressed: () => _mixer.controls.setLearning(true),
        ),
        if (_isPhone ?? false)
          IconButton(
            icon: const Icon(Icons.screen_rotation),
            tooltip: l10n.mixerTurn,
            onPressed: () => _preferences.setLandscape(!_preferences.landscape),
          ),
        IconButton(
          icon: const Icon(Icons.settings),
          tooltip: l10n.synthTooltipSettings,
          onPressed: _openPreferences,
        ),
      ],
    );
  }
}

/// Lays one page of strips out so that all fit on the screen: side by side on
/// a wide one, in two rows of three on a phone held upright.
class _MixerGrid extends StatelessWidget {
  const _MixerGrid({required this.strips});

  final List<Widget> strips;

  /// Least height at which a strip's fader can still be set precisely.
  static const double _minStripHeight = 230;

  /// Width from which the strips of a page fit side by side.
  static const double _wide = 520;

  /// Space around each strip.
  static const double _gap = 4;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= _wide;
          final columns = wide ? KeyboardMixer.pageSize : 3;
          final visibleRows = wide ? 1 : 2;
          final height = max(
            _minStripHeight,
            (constraints.maxHeight - _gap * 2) / visibleRows,
          );
          final width = (constraints.maxWidth - _gap * 2) / columns;
          // Scrolls only on a screen too short for the faders.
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

/// A strip's place, where another strip can be dropped to take it. Lit while
/// one is held over it.
class _StripPlace extends StatelessWidget {
  const _StripPlace({
    super.key,
    required this.onDropped,
    required this.child,
  });

  /// Called with the part dropped here.
  final ValueChanged<String> onDropped;
  final Widget child;

  @override
  Widget build(BuildContext context) => DragTarget<String>(
        onAcceptWithDetails: (details) => onDropped(details.data),
        builder: (context, held, _) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: held.isEmpty ? null : Colors.white24,
            borderRadius: BorderRadius.circular(8),
          ),
          child: child,
        ),
      );
}

/// The empty strip that adds a part and lets the player pick its sound.
class _AddPartTile extends StatelessWidget {
  const _AddPartTile({required this.isFirst});

  /// Whether the mixer is empty, which deserves a word of explanation.
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return OutlinedButton(
      onPressed: () => addMixerSound(context),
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
