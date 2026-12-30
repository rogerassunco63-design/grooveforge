import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:grooveforge/services/stem_engine.dart';

/// Splits songs into empty files, for tests.
class FakeStemEngine extends StemEngine {
  int memory = 12 * 1000 * 1000 * 1000;

  /// Thrown instead of splitting, if set.
  Exception? error;

  /// Called halfway.
  VoidCallback? onSeparate;
  bool isCancelled = false;

  /// What it was last asked for.
  String model = '';
  List<String> outputs = const [];

  @override
  bool get isSupported => true;

  @override
  Future<int> totalMemory() async => memory;

  @override
  Future<bool> separate({
    required String model,
    required String song,
    required List<String> outputs,
    required ValueChanged<double> onProgress,
  }) async {
    this.model = model;
    this.outputs = outputs;
    if (error case final error?) throw error;
    isCancelled = false;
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
