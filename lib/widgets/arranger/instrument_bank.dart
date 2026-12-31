import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/grooveforge_keyboard_plugin.dart';
import '../../services/audio_engine.dart';
import '../../services/keyboard_mixer.dart';
import '../../services/rack_state.dart';
import '../mixer/mixer_sound_picker.dart';
import 'arranger_look.dart';

/// A picture for the instrument called [name], from the words in it.
IconData instrumentIcon(String name) {
  final words = name.toLowerCase();
  bool has(List<String> any) => any.any(words.contains);
  if (has(['organ', 'órg', 'orgao', 'accord', 'acorde', 'sanfona'])) {
    return Icons.view_week;
  }
  if (has(['piano', 'grand', 'key', 'rhodes', 'epiano'])) return Icons.piano;
  if (has(['guit', 'viol', 'bass', 'baixo', 'strat'])) return Icons.music_note;
  if (has(['voice', 'vox', 'choir', 'aah', 'voz', 'coral'])) return Icons.mic;
  if (has(['drum', 'kit', 'perc', 'bater'])) return Icons.album;
  if (has(['string', 'cord', 'pad', 'swell', 'cinem'])) return Icons.waves;
  return Icons.graphic_eq;
}

/// Opens the bank of the instruments in the app to choose the one that part
/// [partId] of [mixer] plays, or a new part without one.
Future<void> showInstrumentBank(
  BuildContext context,
  KeyboardMixer mixer,
  String? partId,
) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: ArrangerLook.panel,
      constraints: const BoxConstraints(maxWidth: 1000),
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.92,
        child: _InstrumentBank(mixer: mixer, partId: partId),
      ),
    );

/// The banks to the left, or above on a narrow screen, and the instruments of
/// the one chosen beside them.
class _InstrumentBank extends StatefulWidget {
  const _InstrumentBank({required this.mixer, required this.partId});

  final KeyboardMixer mixer;
  final String? partId;

  @override
  State<_InstrumentBank> createState() => _InstrumentBankState();
}

class _InstrumentBankState extends State<_InstrumentBank> {
  late final AudioEngine _engine = context.read<AudioEngine>();
  late final RackState _rack = context.read<RackState>();

  /// The soundfont whose instruments are shown.
  late String? _path =
      _part?.soundfontPath ?? _engine.loadedSoundfonts.firstOrNull;

  /// Width from which the banks stand beside the instruments.
  static const double _wide = 600;

  GrooveForgeKeyboardPlugin? get _part =>
      widget.mixer.parts.where((p) => p.id == widget.partId).firstOrNull;

  /// Has the part play preset [program] of [bank], and closes.
  void _choose(int bank, int program) {
    final path = _path;
    if (path == null) return;
    final id = widget.partId ?? widget.mixer.addPart(soundfontPath: path)?.id;
    if (id != null) {
      _rack.setPluginSound(id, path, bank: bank, program: program);
    }
    Navigator.pop(context);
  }

  /// Brings a soundfont in from the device.
  Future<void> _browse() async {
    final path = await browseForSoundfont(context);
    if (path != null && mounted) setState(() => _path = path);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isWide = MediaQuery.sizeOf(context).width >= _wide;
    final banks = [
      for (final path in _engine.loadedSoundfonts)
        _bankTile(soundfontName(l10n, path), path),
      ArrangerButton(
        label: l10n.mixerBrowse,
        icon: Icons.folder_open,
        onPressed: _browse,
        fontSize: 13,
      ),
    ];
    return Column(
      children: [
        _title(l10n),
        Expanded(
          child: isWide
              ? Row(children: [
                  SizedBox(
                    width: 220,
                    child: ListView(
                      itemExtent: 48,
                      padding: const EdgeInsets.all(6),
                      children: banks,
                    ),
                  ),
                  Expanded(child: _presets()),
                ])
              : Column(children: [
                  SizedBox(
                    height: 56,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(6),
                      children: [
                        for (final bank in banks)
                          SizedBox(width: 150, child: bank),
                      ],
                    ),
                  ),
                  Expanded(child: _presets()),
                ]),
        ),
      ],
    );
  }

  Widget _title(AppLocalizations l10n) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                l10n.arrangerBank,
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
            CloseButton(onPressed: () => Navigator.pop(context)),
          ],
        ),
      );

  Widget _bankTile(String name, String path) => ArrangerButton(
        label: name,
        isOn: path == _path,
        onPressed: () => setState(() => _path = path),
        fontSize: 13,
        wraps: true,
      );

  /// The instruments of the bank chosen, the one playing lit.
  Widget _presets() {
    final banks = _engine.sf2Presets[_path] ?? const {};
    final presets = [
      for (final bank in banks.keys.toList()..sort())
        for (final program in banks[bank]!.keys.toList()..sort())
          (bank, program, banks[bank]![program]!),
    ];
    final part = _part;
    return GridView.builder(
      padding: const EdgeInsets.all(6),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 190,
        mainAxisExtent: 52,
      ),
      itemCount: presets.length,
      itemBuilder: (_, index) {
        final (bank, program, name) = presets[index];
        final isOn = part != null &&
            part.soundfontPath == _path &&
            part.bank == bank &&
            part.program == program;
        return ArrangerButton(
          label: name.trim(),
          isOn: isOn,
          color: ArrangerLook.cyan,
          onPressed: () => _choose(bank, program),
          fontSize: 13,
          wraps: true,
        );
      },
    );
  }
}
