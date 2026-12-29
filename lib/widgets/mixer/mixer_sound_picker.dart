import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/audio_engine.dart';
import '../../services/file_picker_service.dart';
import '../../services/rack_state.dart';
import '../../services/sfz_library.dart';
import 'mixer_part_sheet.dart';

/// The name a soundfont file is shown under.
String _soundfontName(AppLocalizations l10n, String path) {
  if (path.endsWith(kDefaultSoundfontFileName)) return l10n.patchDefaultSoundfont;
  // A package is a folder: what follows a dot in its name is no extension.
  if (SfzPackage.isPackage(path)) return p.basename(path);
  return p.basenameWithoutExtension(path);
}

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
  await FilePickerService.clearCopies();
  navigator.pop();
  // The engine reports a failure itself, and hands the original path back.
  return engine.loadedSoundfonts.contains(path) ? path : null;
}

/// What went wrong with an SFZ import, in the player's language.
String _problemText(AppLocalizations l10n, SfzImportProblem problem) =>
    switch (problem) {
      SfzImportProblem.noSfz => l10n.sfzNoInstrument,
      SfzImportProblem.notAZip => l10n.sfzNotAZip,
      SfzImportProblem.noSpace => l10n.sfzNoSpace,
      SfzImportProblem.unreadable => l10n.sfzUnreadable,
    };

/// Lets the player bring in SFZ instruments, from a folder or, when [zip] is
/// set, from a .zip. Returns the package's path, or null.
Future<String?> importSfz(BuildContext context, {required bool zip}) async {
  final engine = context.read<AudioEngine>();
  final l10n = AppLocalizations.of(context)!;
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);
  final megabytes = ValueNotifier(0);

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: _CopyDialog(megabytes: megabytes),
    ),
  );
  String? path;
  try {
    path = await SfzLibrary.pick(
      zip: zip,
      onProgress: (count) => megabytes.value = count,
    );
    if (path != null) await engine.loadSoundfont(File(path));
  } on SfzImportException catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text(_problemText(l10n, e.problem))),
    );
  }
  navigator.pop();
  return engine.loadedSoundfonts.contains(path) ? path : null;
}

/// How much of an SFZ package has been copied: some take minutes.
class _CopyDialog extends StatelessWidget {
  const _CopyDialog({required this.megabytes});

  final ValueNotifier<int> megabytes;

  @override
  Widget build(BuildContext context) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(
              child: ValueListenableBuilder<int>(
                valueListenable: megabytes,
                builder: (context, count, _) => Text(
                  AppLocalizations.of(context)!.sfzCopying(count),
                ),
              ),
            ),
          ],
        ),
      );
}

/// Lets the player choose a sound the app already has, or fetch one from the
/// device. Returns its path, or null.
Future<String?> chooseMixerSound(BuildContext context) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const _SoundList(),
    );

/// Adds a part to the mixer with a sound the player chooses, then opens its
/// settings.
Future<void> addMixerSound(BuildContext context) async {
  final path = await chooseMixerSound(context);
  if (path == null || !context.mounted) return;
  final part = context.read<RackState>().mixer.addPart(soundfontPath: path);
  if (part == null) return;
  await showMixerPartSheet(context, part.id);
}

/// The soundfonts already loaded, under a way to fetch another. Closes with
/// the path of the one chosen.
class _SoundList extends StatelessWidget {
  const _SoundList();

  /// Fetches a sound with [fetch] and, once loaded, chooses it.
  Future<void> _fetch(
    BuildContext context,
    Future<String?> Function(BuildContext context) fetch,
  ) async {
    final path = await fetch(context);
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
          onTap: () => _fetch(context, browseForSoundfont),
        ),
        if (SfzLibrary.isSupported) ...[
          ListTile(
            leading: const Icon(Icons.library_music_outlined),
            title: Text(l10n.sfzImportFolder),
            onTap: () => _fetch(context, (c) => importSfz(c, zip: false)),
          ),
          ListTile(
            leading: const Icon(Icons.folder_zip_outlined),
            title: Text(l10n.sfzImportZip),
            onTap: () => _fetch(context, (c) => importSfz(c, zip: true)),
          ),
        ],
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
