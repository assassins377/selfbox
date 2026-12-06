import 'package:material_ui/material_ui.dart';

/// Telegram-style message bubble: rounded rectangle with an optional tail
/// curling out of the bottom corner (right for own messages, left otherwise).
class BubbleBorder extends ShapeBorder {
  const BubbleBorder({required this.out, this.tail = true, this.radius = 16});

  final bool out;
  final bool tail;
  final double radius;
  static const double tailWidth = 7;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final r = Radius.circular(radius);
    final small = const Radius.circular(3);
    final body = Path()
      ..addRRect(
        RRect.fromRectAndCorners(
          rect,
          topLeft: r,
          topRight: r,
          bottomLeft: tail && !out ? Radius.zero : (out ? r : small),
          bottomRight: tail && out ? Radius.zero : (out ? small : r),
        ),
      );
    if (!tail) return body;
    final t = Path();
    if (out) {
      t
        ..moveTo(rect.right, rect.bottom - 12)
        ..lineTo(rect.right, rect.bottom)
        ..lineTo(rect.right - 6, rect.bottom)
        ..quadraticBezierTo(
          rect.right + 1,
          rect.bottom,
          rect.right + tailWidth,
          rect.bottom + 0.5,
        )
        ..quadraticBezierTo(
          rect.right + 1,
          rect.bottom - 3,
          rect.right,
          rect.bottom - 12,
        )
        ..close();
    } else {
      t
        ..moveTo(rect.left, rect.bottom - 12)
        ..lineTo(rect.left, rect.bottom)
        ..lineTo(rect.left + 6, rect.bottom)
        ..quadraticBezierTo(
          rect.left - 1,
          rect.bottom,
          rect.left - tailWidth,
          rect.bottom + 0.5,
        )
        ..quadraticBezierTo(
          rect.left - 1,
          rect.bottom - 3,
          rect.left,
          rect.bottom - 12,
        )
        ..close();
    }
    return Path.combine(PathOperation.union, body, t);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}
