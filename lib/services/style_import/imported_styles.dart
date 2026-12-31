import '../../models/arranger_style.dart';
import 'soundfont_writer.dart';

/// Why a file could not be imported.
enum StyleImportProblem {
  /// It is not a kind of file the app knows.
  unknownFile,

  /// It is known, but holds no rhythm.
  noStyles,

  /// It is a Yamaha expansion pack, not a style.
  pack,
}

/// Tells the interface that a file could not be imported.
class StyleImportException implements Exception {
  /// Creates the exception for [problem].
  const StyleImportException(this.problem);

  final StyleImportProblem problem;

  @override
  String toString() => 'StyleImportException: ${problem.name}';
}

/// What a file gave: its styles, and the sounds they play if it has them.
class ImportedStyles {
  /// Creates the result of an import.
  const ImportedStyles(this.styles, {this.presets = const []});

  final List<ArrangerStyle> styles;

  /// The file's own sounds. Without any, the styles play the app's.
  final List<WriterPreset> presets;
}
