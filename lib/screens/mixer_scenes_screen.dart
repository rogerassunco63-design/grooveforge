import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/mixer_scene.dart';
import '../services/audio_engine.dart';
import '../services/file_picker_service.dart';
import '../services/mixer_backup.dart';
import '../services/mixer_scenes.dart';
import '../services/rack_state.dart';
import '../widgets/mixer/mixer_master_strip.dart';
import '../widgets/mixer/mixer_strip.dart' show mixerPartName, partColor;

/// The player's scenes as a wall of buttons: one touch changes every sound,
/// level and layer of the mixer at once.
///
/// A free place saves the mixer as it is now; holding a scene down offers to
/// replace, rename or delete it.
class MixerScenesScreen extends StatefulWidget {
  /// Creates the wall of scenes.
  const MixerScenesScreen({super.key});

  @override
  State<MixerScenesScreen> createState() => _MixerScenesScreenState();
}

/// What can be done with a copy of all the scenes.
enum _BackupAction { save, restore }

/// What can be done to a scene held down.
enum _SceneAction { replace, rename, delete }

class _MixerScenesScreenState extends State<MixerScenesScreen> {
  /// Width from which the buttons stand four abreast instead of two.
  static const double _wide = 600;

  final MixerScenes _scenes = MixerScenes.instance;

  /// The page shown, starting on the one with the scene now playing.
  late int _page = (_scenes.current ?? 0) ~/ MixerScenes.pageSize;

  @override
  void initState() {
    super.initState();
    _scenes.load();
  }

  /// Calls the scene in [place], or saves the mixer there when it is free.
  void _touch(int place) {
    final scene = _scenes[place];
    if (scene == null) {
      _saveHere(place);
      return;
    }
    context.read<RackState>().mixer.applyScene(scene);
    _scenes.select(place);
  }

  /// Saves the mixer in [place], under a name the player confirms.
  Future<void> _saveHere(int place, {String? name}) async {
    final mixer = context.read<RackState>().mixer;
    final engine = context.read<AudioEngine>();
    final parts = mixer.parts;
    if (parts.isEmpty) return;
    final suggested =
        name ?? parts.map((p) => mixerPartName(engine, p)).join(' + ');
    final chosen = await _askName(suggested);
    if (chosen == null) return;
    await _scenes.put(
      place,
      MixerScene(name: chosen, parts: mixer.parts.map(ScenePart.of).toList()),
    );
    _scenes.select(place);
  }

  /// Asks for a scene's name; null when the player backs out.
  Future<String?> _askName(String suggested) => showDialog<String>(
        context: context,
        builder: (_) => _NameDialog(suggested: suggested),
      );

  /// Offers what can be done to the scene in [place].
  Future<void> _showActions(int place) async {
    final scene = _scenes[place];
    if (scene == null) return;
    final action = await showModalBottomSheet<_SceneAction>(
      context: context,
      useSafeArea: true,
      builder: (_) => _SceneActions(name: scene.name),
    );
    if (!mounted) return;
    switch (action) {
      case _SceneAction.replace:
        await _saveHere(place, name: scene.name);
      case _SceneAction.rename:
        final name = await _askName(scene.name);
        if (name == null) return;
        await _scenes.put(place, MixerScene(name: name, parts: scene.parts));
      case _SceneAction.delete:
        await _scenes.remove(place);
      case null:
        return;
    }
  }

  /// Saves or restores a copy of every scene.
  Future<void> _backUp(_BackupAction action) async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    String? message;
    try {
      message = switch (action) {
        _BackupAction.save => await _saveCopy(l10n),
        _BackupAction.restore => await _restoreCopy(l10n),
      };
    } on IOException {
      message = l10n.mixerBackupFailed;
    }
    if (message == null) return;
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  /// Writes the copy where the player chooses. Returns what to tell them, or
  /// null when they back out.
  Future<String?> _saveCopy(AppLocalizations l10n) async {
    final controls = context.read<RackState>().mixer.controls;
    final bytes = utf8.encode(MixerBackup.encode(_scenes, controls));
    // On a computer the dialog only gives a path; elsewhere it also writes.
    final isDesktop = !kIsWeb && !Platform.isAndroid && !Platform.isIOS;
    final path = await FilePickerService.saveFile(
      context: context,
      dialogTitle: l10n.mixerBackupSave,
      fileName: MixerBackup.fileName,
      allowedExtensions: const ['json'],
      bytes: isDesktop ? null : bytes,
    );
    if (path == null) return null;
    if (isDesktop) await File(path).writeAsBytes(bytes);
    return l10n.mixerBackupSaved;
  }

  /// Reads a copy the player chooses. Returns what to tell them, or null when
  /// they back out.
  Future<String?> _restoreCopy(AppLocalizations l10n) async {
    final controls = context.read<RackState>().mixer.controls;
    final path = await FilePickerService.pickFile(
      context: context,
      dialogTitle: l10n.mixerBackupRestore,
    );
    if (path == null) return null;
    // Read as bytes: any file can be picked, even one that is not text.
    final bytes = await File(path).readAsBytes();
    final text = utf8.decode(bytes, allowMalformed: true);
    await FilePickerService.clearCopies();
    final count = await MixerBackup.restore(text, _scenes, controls);
    return count == null
        ? l10n.mixerBackupInvalid
        : l10n.mixerBackupRestored(count);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final first = _page * MixerScenes.pageSize;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: MediaQuery.sizeOf(context).height < 480 ? 40 : null,
        title: Text(l10n.mixerScenes),
        actions: [
          IconButton(
            icon: const Icon(Icons.chevron_left),
            tooltip: l10n.mixerScenesPrevious,
            onPressed: _page > 0 ? () => setState(() => _page--) : null,
          ),
          Text('${first + 1}–${first + MixerScenes.pageSize}'),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            tooltip: l10n.mixerScenesNext,
            onPressed: _page < MixerScenes.pageCount - 1
                ? () => setState(() => _page++)
                : null,
          ),
          PopupMenuButton<_BackupAction>(
            onSelected: _backUp,
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _BackupAction.save,
                child: Text(l10n.mixerBackupSave),
              ),
              PopupMenuItem(
                value: _BackupAction.restore,
                child: Text(l10n.mixerBackupRestore),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: ListenableBuilder(
                listenable: _scenes,
                builder: (context, _) => _buildPage(first),
              ),
            ),
            const MixerMasterStrip(),
          ],
        ),
      ),
    );
  }

  /// One page of buttons, stretched to fill the screen without scrolling.
  Widget _buildPage(int first) => LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= _wide ? 4 : 2;
          final rows = MixerScenes.pageSize ~/ columns;
          return Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              children: [
                for (var row = 0; row < rows; row++)
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var column = 0; column < columns; column++)
                          Expanded(child: _tile(first + row * columns + column)),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      );

  /// The button of [place].
  Widget _tile(int place) => _SceneTile(
        number: place + 1,
        scene: _scenes[place],
        isCurrent: _scenes.current == place,
        onTap: () => _touch(place),
        onLongPress: () => _showActions(place),
      );
}

/// One place on the wall: the scene's name over a dash per part, or an
/// invitation to save.
class _SceneTile extends StatelessWidget {
  const _SceneTile({
    required this.number,
    required this.scene,
    required this.isCurrent,
    required this.onTap,
    required this.onLongPress,
  });

  final int number;
  final MixerScene? scene;
  final bool isCurrent;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scene = this.scene;
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.all(3),
      child: Material(
        color: isCurrent
            ? accent.withValues(alpha: 0.35)
            : Colors.white.withValues(alpha: scene == null ? 0.03 : 0.1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: isCurrent ? accent : Colors.white12,
            width: isCurrent ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: scene == null ? null : onLongPress,
          child: Stack(
            children: [
              Positioned(
                left: 8,
                top: 4,
                child: Text(
                  '$number',
                  style: const TextStyle(fontSize: 11, color: Colors.white54),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: scene == null
                      ? const Icon(Icons.add, color: Colors.white24)
                      : _SceneLabel(scene: scene),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A scene's name and, under it, one coloured dash per part.
class _SceneLabel extends StatelessWidget {
  const _SceneLabel({required this.scene});

  final MixerScene scene;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              scene.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                height: 1.15,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 5),
          // Fifteen parts are wider than a small button.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < scene.parts.length; i++)
                  Container(
                    width: 12,
                    height: 3,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    color: partColor(i + 1),
                  ),
              ],
            ),
          ),
        ],
      );
}

/// The menu of a scene held down.
class _SceneActions extends StatelessWidget {
  const _SceneActions({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final choices = [
      (_SceneAction.replace, Icons.save_outlined, l10n.mixerSceneReplace),
      (_SceneAction.rename, Icons.edit_outlined, l10n.rackRenameModule),
      (_SceneAction.delete, Icons.delete_outline, l10n.rackRemove),
    ];
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          title: Text(
            name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        for (final (action, icon, label) in choices)
          ListTile(
            leading: Icon(icon),
            title: Text(label),
            onTap: () => Navigator.pop(context, action),
          ),
      ],
    );
  }
}

/// Asks for a scene's name, with a suggestion ready to keep or type over.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.suggested});

  final String suggested;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.suggested)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.suggested.length,
        );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Closes with the name typed, unless it is blank.
  void _confirm() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      // The keyboard leaves little height to a phone on its side.
      scrollable: true,
      title: Text(l10n.mixerSceneName),
      content: TextField(
        controller: _name,
        autofocus: true,
        onSubmitted: (_) => _confirm(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.actionCancel),
        ),
        TextButton(onPressed: _confirm, child: Text(l10n.actionSave)),
      ],
    );
  }
}
