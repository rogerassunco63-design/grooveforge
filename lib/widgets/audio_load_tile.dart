import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/gfpa_android_bindings.dart';

/// Shows how hard the audio engine works on Android, to tell why it clicks:
/// a load near 100 % or a rising count of dropouts means the device cannot
/// keep up; neither means that the cause lies elsewhere.
///
/// A tap starts the measurement over.
class AudioLoadTile extends StatefulWidget {
  /// Creates the tile.
  const AudioLoadTile({super.key});

  @override
  State<AudioLoadTile> createState() => _AudioLoadTileState();
}

class _AudioLoadTileState extends State<AudioLoadTile> {
  final GfpaAndroidBindings _audio = GfpaAndroidBindings.instance;

  /// Refreshes the numbers while the tile is on screen.
  late final Timer _timer;

  int _load = 0;

  /// Dropouts since the stream opened, and at the last [_reset].
  int _dropouts = 0;
  int _dropoutsBefore = 0;

  @override
  void initState() {
    super.initState();
    _read();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _read());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _read() {
    setState(() {
      _load = _audio.oboeStreamGetPeakLoad();
      _dropouts = _audio.oboeStreamGetXrunCount();
      // Another stream counts from zero again.
      if (_dropouts < _dropoutsBefore) _dropoutsBefore = 0;
    });
  }

  /// Starts over.
  void _reset() {
    _audio.oboeStreamGetPeakLoad(reset: true);
    _dropoutsBefore = _dropouts;
    _read();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final dropouts = (_dropouts - _dropoutsBefore).clamp(0, 1 << 31);
    return ListTile(
      leading: const Icon(Icons.speed, color: Colors.grey),
      title: Text(l10n.audioLoadTitle),
      subtitle: Text(l10n.audioLoadHint),
      trailing: Text(
        l10n.audioLoadValue(_load, dropouts),
        textAlign: TextAlign.end,
        style: const TextStyle(
          fontWeight: FontWeight.bold,
          color: Colors.blueAccent,
        ),
      ),
      onTap: _reset,
    );
  }
}
