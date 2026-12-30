import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

/// Which page of strips is shown, with an arrow to each side: the finger can
/// also slide the page, but nothing else says that there is another.
class MixerPageSwitch extends StatelessWidget {
  /// Creates the switch for [page] (from 0) of [count].
  const MixerPageSwitch({
    super.key,
    required this.page,
    required this.count,
    required this.onChanged,
  });

  final int page;
  final int count;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.chevron_left),
          tooltip: l10n.mixerScenesPrevious,
          onPressed: page > 0 ? () => onChanged(page - 1) : null,
        ),
        Text('${page + 1}/$count'),
        IconButton(
          icon: const Icon(Icons.chevron_right),
          tooltip: l10n.mixerScenesNext,
          onPressed: page < count - 1 ? () => onChanged(page + 1) : null,
        ),
      ],
    );
  }
}
