import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// Lists the instruments of a soundfont (.sf2).
///
/// A soundfont is a RIFF file: chunks, each with a four-letter name and a
/// size, some holding other chunks. The recordings make up nearly all of it,
/// up to gigabytes, so they are stepped over: only the preset headers are read
/// into memory.
class Sf2Parser {
  /// Size of a chunk's name and size, before its content.
  static const int _headerSize = 8;

  /// Size of one preset header, as the SF2 specification sets it.
  static const int _presetSize = 38;

  /// Reads the soundfont at [path] as Bank → Program → Preset name. Empty when
  /// it cannot be read or is not a soundfont.
  static Future<Map<int, Map<int, String>>> parsePresets(String path) async {
    RandomAccessFile? file;
    try {
      file = await File(path).open();
      final end = await file.length();
      if (await _nameAt(file, 0) != 'RIFF') return {};
      if (await _nameAt(file, _headerSize) != 'sfbk') return {};
      final data = await _findList(file, 'pdta', start: 12, end: end);
      if (data == null) return {};
      final headers =
          await _find(file, 'phdr', start: data.start + 4, end: data.end);
      if (headers == null) return {};
      await file.setPosition(headers.start);
      return _readPresets(await file.read(headers.end - headers.start));
    } catch (e) {
      debugPrint('Error parsing SF2 presets: $e');
      return {};
    } finally {
      await file?.close();
    }
  }

  /// The four letters at [offset].
  static Future<String> _nameAt(RandomAccessFile file, int offset) async {
    await file.setPosition(offset);
    return String.fromCharCodes(await file.read(4));
  }

  /// Where the content of the first chunk called [name] lies between [start]
  /// and [end], or null. [accept] can turn a chunk down by its content.
  static Future<({int start, int end})?> _find(
    RandomAccessFile file,
    String name, {
    required int start,
    required int end,
    Future<bool> Function(int content)? accept,
  }) async {
    var offset = start;
    while (offset + _headerSize <= end) {
      await file.setPosition(offset);
      final header = await file.read(_headerSize);
      if (header.length < _headerSize) return null;
      final size = ByteData.sublistView(header).getUint32(4, Endian.little);
      final content = offset + _headerSize;
      final isNamed = String.fromCharCodes(header, 0, 4) == name;
      if (isNamed && (accept == null || await accept(content))) {
        return (start: content, end: content + size);
      }
      // Chunks start on even offsets.
      offset = content + size + (size & 1);
    }
    return null;
  }

  /// Where the list of chunks of kind [kind] lies, as in [_find].
  static Future<({int start, int end})?> _findList(
    RandomAccessFile file,
    String kind, {
    required int start,
    required int end,
  }) =>
      _find(
        file,
        'LIST',
        start: start,
        end: end,
        accept: (content) async => await _nameAt(file, content) == kind,
      );

  /// Reads the preset headers in [bytes]. The last one only marks the end.
  static Map<int, Map<int, String>> _readPresets(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final presets = <int, Map<int, String>>{};
    for (var at = 0; at + _presetSize * 2 <= bytes.length; at += _presetSize) {
      // Twenty letters, cut at the first zero.
      final name = bytes.skip(at).take(20).takeWhile((c) => c != 0);
      final program = data.getUint16(at + 20, Endian.little);
      final bank = data.getUint16(at + 22, Endian.little);
      presets.putIfAbsent(bank, () => {})[program] = String.fromCharCodes(name);
    }
    return presets;
  }
}
