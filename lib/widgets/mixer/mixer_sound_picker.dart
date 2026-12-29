import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/audio_engine.dart';
import '../../services/file_picker_service.dart';
import '../../services/rack_state.dart';
import 'mixer_part_sheet.dart';

/// The name a soundfont file is shown under.
String _soundfontName(AppLocalizations l10n, String path) =>
    path.endsWith(kDefaultSoundfontFileName)
        ? l10n.patchDefaultSoundfont
        : p.basenameWithoutExtension(path);

/// Lets the player pick an .sf2 file on the device and loads it into the app.
///
/// Returns the path it is now known by, or null when nothing was picked or
/// the file could not be read.
Future<String?> browseForSoundfont(BuildContext context) async {
  final engine = context.read<AudioEngine>();
  final navigator = Navigator.of(context, rootNavigator: true);

  final picked = await FilePickerService.pickFile(
    context: context,
    allowedExtensions: ['sf2', 'SF2'],
  );
  if (picked == null || !context.mounted) return null;

  // A large file takes seconds to copy: show that something is happening.
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(child: CircularProgressIndicator()),
    ),
  );
  final path = await engine.loadSoundfont(File(picked));
  navigator.pop();
  // The engine reports a failure itself, and hands the original path back.
  return engine.loadedSoundfonts.contains(path) ? path : null;
}

/// Adds a part to the mixer: the player picks a sound the app already has,
/// or fetches one from the device, then sets it up.
Future<void> addMixerSound(BuildContext context) async {
  final path = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => const _SoundList(),
  );
  if (path == null || !context.mounted) return;
  final part = context.read<RackState>().mixer.addPart(soundfontPath: path);
  if (part == null) return;
  await showMixerPartSheet(context, part.id);
}

/// The soundfonts already loaded, under a way to fetch another. Closes with
/// the path of the one chosen.
class _SoundList extends StatelessWidget {
  const _SoundList();

  /// Fetches a file and, once loaded, chooses it.
  Future<void> _browse(BuildContext context) async {
    final path = await browseForSoundfont(context);
    if (path == null || !context.mounted) return;
    Navigator.pop(context, path);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final soundfonts = context.read<AudioEngine>().loadedSoundfonts;
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          leading: const Icon(Icons.folder_open),
          title: Text(l10n.mixerBrowse),
          onTap: () => _browse(context),
        ),
        const Divider(height: 1),
        for (final path in soundfonts)
          ListTile(
            leading: const Icon(Icons.piano),
            title: Text(_soundfontName(l10n, path)),
            onTap: () => Navigator.pop(context, path),
          ),
      ],
    );
  }
}
