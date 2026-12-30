import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:grooveforge/services/stem_engine.dart';

/// Splits songs into empty files, for tests.
class FakeStemEngine extends StemEngine {
  /// Thrown instead of splitting, if set.
  Exception? error;

  /// Called halfway.
  VoidCallback? onSeparate;
  bool isCancelled = false;

  /// Whether it was last asked to take its time.
  bool isGentle = false;

  /// What it was last asked for.
  List<String> outputs = const [];

  @override
  bool get isSupported => true;

  @override
  Future<bool> separate({
    required String song,
    required List<String> outputs,
    required bool isGentle,
    required ValueChanged<double> onProgress,
  }) async {
    this.outputs = outputs;
    this.isGentle = isGentle;
    if (error case final error?) throw error;
    isCancelled = false;
    onProgress(0);
    onProgress(0.42);
    onSeparate?.call();
    if (isCancelled) return false;
    for (final path in outputs) {
      await File(path).writeAsString('stem');
    }
    onProgress(1);
    return true;
  }

  @override
  Future<void> cancel() async => isCancelled = true;
}
