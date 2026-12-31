import 'package:flutter/material.dart';

/// The colours of the arranger: what is chosen is amber, what plays or can be
/// played is cyan, on the app's dark panels.
abstract final class ArrangerLook {
  static const Color amber = Color(0xFFFFB74D);
  static const Color cyan = Color(0xFF4DD0E1);
  static const Color panel = Color(0xFF1E1D26);
  static const Color button = Color(0xFF2A2833);
  static const Color screen = Color(0xFF0E1C24);
}

/// A button of the arranger, large enough to be hit without looking.
class ArrangerButton extends StatelessWidget {
  /// Creates a button named [label].
  const ArrangerButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isOn = false,
    this.isWaiting = false,
    this.color = ArrangerLook.amber,
    this.fontSize = 15,
    this.wraps = false,
  });

  final String label;

  /// Null shows the button dimmed.
  final VoidCallback? onPressed;
  final IconData? icon;

  /// Whether it is lit, in [color].
  final bool isOn;

  /// Whether it will be lit soon: only its edge is.
  final bool isWaiting;
  final Color color;
  final double fontSize;

  /// Whether a long name takes two lines, rather than being drawn smaller.
  final bool wraps;

  @override
  Widget build(BuildContext context) {
    final ink = isOn
        ? Colors.black
        : onPressed == null
            ? Colors.white38
            : Colors.white;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: isOn ? color : ArrangerLook.button,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: isOn || isWaiting ? color : Colors.white24,
            width: isWaiting ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          // At the touch, not when the finger leaves: this is played in time.
          onTapDown: onPressed == null ? null : (_) => onPressed!(),
          onTap: onPressed == null ? null : () {},
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: wraps
                  ? _lines(ink)
                  : FittedBox(fit: BoxFit.scaleDown, child: _face(ink)),
            ),
          ),
        ),
      ),
    );
  }

  /// The name alone, on two lines at most.
  Widget _lines(Color ink) => Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: fontSize,
          height: 1.1,
          fontWeight: FontWeight.bold,
          color: ink,
        ),
      );

  /// The icon, when there is one, and the name.
  Widget _face(Color ink) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: fontSize + 5, color: ink),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.bold,
              color: ink,
            ),
          ),
        ],
      );
}
