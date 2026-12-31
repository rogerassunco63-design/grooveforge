import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/arranger_style.dart';
import '../../services/arranger.dart';
import '../../services/arranger_library.dart';
import '../../services/file_picker_service.dart';
import '../../services/style_import/imported_styles.dart';
import 'arranger_look.dart';

/// Shows the rhythms to choose from. The one touched is used at once, and the
/// list stays open to try others.
Future<void> showArrangerStyles(BuildContext context, Arranger arranger) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: ArrangerLook.panel,
      constraints: const BoxConstraints(maxWidth: 1000),
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.92,
        child: ListenableBuilder(
          listenable: arranger,
          builder: (context, _) => _StyleList(arranger: arranger),
        ),
      ),
    );

/// The player's rhythms, file by file, then the app's.
class _StyleList extends StatelessWidget {
  const _StyleList({required this.arranger});

  final Arranger arranger;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: ArrangerButton(
                label: l10n.arrangerImport,
                icon: Icons.file_open,
                onPressed: () => importArrangerStyles(context, arranger),
              ),
            ),
          ),
        ),
        for (final pack in arranger.packs) ...[
          _header(pack.name, onDelete: () => _delete(context, pack)),
          _grid(pack.styles),
        ],
        _header(l10n.arrangerOwnStyles),
        _grid(arranger.ownStyles),
      ],
    );
  }

  Widget _header(String name, {VoidCallback? onDelete}) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 6, 0),
          child: SizedBox(
            height: 40,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: ArrangerLook.cyan),
                  ),
                ),
                if (onDelete != null)
                  Builder(
                    builder: (context) => IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: MaterialLocalizations.of(context)
                          .deleteButtonTooltip,
                      onPressed: onDelete,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _grid(List<ArrangerStyle> styles) => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            mainAxisExtent: 56,
          ),
          itemCount: styles.length,
          itemBuilder: (_, index) => ArrangerButton(
            label: styles[index].name,
            isOn: arranger.style?.id == styles[index].id,
            onPressed: () => arranger.choose(styles[index]),
            wraps: true,
          ),
        ),
      );

  /// Deletes [pack] once the player has agreed.
  Future<void> _delete(BuildContext context, StylePack pack) async {
    final l10n = AppLocalizations.of(context)!;
    final labels = MaterialLocalizations.of(context);
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(l10n.arrangerDeletePack(pack.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(labels.cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(labels.deleteButtonTooltip),
          ),
        ],
      ),
    );
    if (isSure ?? false) await arranger.removePack(pack);
  }
}

/// Lets the player pick a file of rhythms and brings them into [arranger].
Future<void> importArrangerStyles(
  BuildContext context,
  Arranger arranger,
) async {
  final l10n = AppLocalizations.of(context)!;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  // Any file: Android knows none of these kinds by name.
  final path = await FilePickerService.pickFile(context: context);
  if (path == null || !context.mounted) return;
  // A set with its sounds takes a while.
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(child: Text(l10n.arrangerImporting)),
          ],
        ),
      ),
    ),
  );
  String message;
  try {
    final pack = await arranger.import(path);
    message = l10n.arrangerImported(pack.styles.length);
  } on StyleImportException catch (e) {
    message = _problemText(l10n, e.problem);
  } on Exception catch (e) {
    debugPrint('importArrangerStyles: $e');
    message = l10n.arrangerUnknownFile;
  }
  await FilePickerService.clearCopies();
  navigator.pop();
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

/// What went wrong, in the player's language.
String _problemText(AppLocalizations l10n, StyleImportProblem problem) =>
    switch (problem) {
      StyleImportProblem.unknownFile => l10n.arrangerUnknownFile,
      StyleImportProblem.noStyles => l10n.arrangerNoStyles,
      StyleImportProblem.pack => l10n.arrangerPackFile,
    };
