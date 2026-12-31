import 'package:flutter/material.dart';

import '../../services/arranger.dart';
import '../../services/keyboard_mixer.dart';
import 'arranger_look.dart';

/// A small keyboard: to the left of the split a touch gives the chord, to the
/// right it plays the sounds of the mixer. The notes of the chord are lit.
class ArrangerKeyboard extends StatefulWidget {
  /// Creates the keyboard of [arranger], playing on [mixer].
  const ArrangerKeyboard({
    super.key,
    required this.arranger,
    required this.mixer,
  });

  final Arranger arranger;
  final KeyboardMixer mixer;

  @override
  State<ArrangerKeyboard> createState() => _ArrangerKeyboardState();
}

class _ArrangerKeyboardState extends State<ArrangerKeyboard> {
  /// First key shown, C2.
  static const int _firstKey = 36;

  /// Width from which a third octave fits.
  static const double _wide = 600;

  /// How hard a touch plays.
  static const int _velocity = 100;

  /// The key under each finger.
  final Map<int, int> _pressed = {};

  Arranger get _arranger => widget.arranger;

  /// Presses the key under a finger.
  void _press(PointerDownEvent event, _Keys keys) {
    final key = keys.at(event.localPosition);
    if (key == null) return;
    setState(() => _pressed[event.pointer] = key);
    if (!_arranger.takeKey(0x90, key, _velocity)) {
      widget.mixer.playKey(key, _velocity);
    }
  }

  /// Releases the key a finger was on.
  void _release(PointerEvent event) {
    final key = _pressed.remove(event.pointer);
    if (key == null) return;
    setState(() {});
    // The key played may not be the arranger's any more: let go of both.
    _arranger.takeKey(0x80, key, 0);
    widget.mixer.releaseKey(key);
  }

  @override
  void dispose() {
    for (final key in _pressed.values) {
      _arranger.takeKey(0x80, key, 0);
      widget.mixer.releaseKey(key);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final keys = _Keys(
            constraints.biggest,
            _firstKey,
            constraints.maxWidth >= _wide ? 3 : 2,
          );
          return Listener(
            onPointerDown: (event) => _press(event, keys),
            onPointerUp: _release,
            onPointerCancel: _release,
            child: CustomPaint(
              size: constraints.biggest,
              painter: _KeyboardPainter(
                keys: keys,
                pressed: _pressed.values.toSet(),
                chord: _litSteps(),
                split: _arranger.followsLeft ? _arranger.split : null,
              ),
            ),
          );
        },
      );

  /// The pitch classes of the chord followed.
  Set<int> _litSteps() {
    final chord = _arranger.chord;
    if (chord == null) return const {};
    final shape = chord.shape;
    return {
      for (final step in const [0, 4, 7, 11])
        (chord.root + step + shape[step]) % 12,
      chord.bass,
    };
  }
}

/// Where the keys lie in [size].
class _Keys {
  _Keys(this.size, this.first, int octaves) : count = octaves * 12;

  final Size size;

  /// The first key, a C, and how many there are.
  final int first;
  final int count;

  /// White keys to the left of each step of the octave.
  static const List<int> _whites = [0, 1, 1, 2, 2, 3, 4, 4, 5, 5, 6, 6];
  static const Set<int> _blacks = {1, 3, 6, 8, 10};

  double get _width => size.width / (count ~/ 12 * 7);

  static bool isBlack(int key) => _blacks.contains(key % 12);

  /// The place of [key].
  Rect of(int key) {
    final step = (key - first) % 12;
    final left = ((key - first) ~/ 12 * 7 + _whites[step]) * _width;
    if (!isBlack(key)) return Rect.fromLTWH(left, 0, _width, size.height);
    return Rect.fromLTWH(
        left - _width * 0.3, 0, _width * 0.6, size.height * 0.6);
  }

  /// The key at [point]: a black one first, as it lies above.
  int? at(Offset point) {
    int? white;
    for (var key = first; key < first + count; key++) {
      if (!of(key).contains(point)) continue;
      if (isBlack(key)) return key;
      white = key;
    }
    return white;
  }
}

/// Draws the keys.
class _KeyboardPainter extends CustomPainter {
  _KeyboardPainter({
    required this.keys,
    required this.pressed,
    required this.chord,
    required this.split,
  });

  final _Keys keys;
  final Set<int> pressed;

  /// Pitch classes to light to the left of the split.
  final Set<int> chord;

  /// Lowest key of the right hand, or null without a left one.
  final int? split;

  @override
  void paint(Canvas canvas, Size size) {
    for (final black in [false, true]) {
      for (var key = keys.first; key < keys.first + keys.count; key++) {
        if (_Keys.isBlack(key) == black) _paintKey(canvas, key);
      }
    }
    _paintSplit(canvas);
  }

  /// Draws [key] in its colour.
  void _paintKey(Canvas canvas, int key) {
    final place = RRect.fromRectAndCorners(
      keys.of(key).deflate(0.75),
      bottomLeft: const Radius.circular(4),
      bottomRight: const Radius.circular(4),
    );
    canvas.drawRRect(place, Paint()..color = _colorOf(key));
  }

  Color _colorOf(int key) {
    if (pressed.contains(key)) return ArrangerLook.amber;
    final isLeft = split != null && key < split!;
    final isBlack = _Keys.isBlack(key);
    if (isLeft && chord.contains(key % 12)) {
      return isBlack ? const Color(0xFF00838F) : ArrangerLook.cyan;
    }
    if (isBlack) return const Color(0xFF17161D);
    // The left hand's keys are a little darker.
    return isLeft ? const Color(0xFFB9C6CC) : const Color(0xFFEDEDED);
  }

  /// Marks where the right hand begins.
  void _paintSplit(Canvas canvas) {
    final key = split;
    if (key == null || key <= keys.first || key >= keys.first + keys.count) {
      return;
    }
    final x = keys.of(key).left;
    canvas.drawRect(
      Rect.fromLTWH(x - 1.5, 0, 3, keys.size.height),
      Paint()..color = ArrangerLook.amber,
    );
  }

  @override
  bool shouldRepaint(_KeyboardPainter old) => true;
}
