import 'package:material_ui/material_ui.dart';

const _palette = <(Color, Color)>[
  (Color(0xFFFF885E), Color(0xFFFF516A)),
  (Color(0xFFFFCD6A), Color(0xFFFFA85C)),
  (Color(0xFF82B1FF), Color(0xFF665FFF)),
  (Color(0xFFA0DE7E), Color(0xFF54CB68)),
  (Color(0xFF53EDD6), Color(0xFF28C9B7)),
  (Color(0xFF72D5FD), Color(0xFF2A9EF1)),
  (Color(0xFFE0A2F3), Color(0xFFD669ED)),
];

int _hash(String s) {
  var h = 0;
  for (final c in s.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return h;
}

/// Stable colour of a device / sender (used for avatars and sender names).
Color senderColor(String seed, {bool dark = false}) {
  final c = _palette[_hash(seed) % _palette.length].$2;
  return dark
      ? Color.lerp(c, Colors.white, 0.25)!
      : Color.lerp(c, Colors.black, 0.12)!;
}

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  final l = parts.toList();
  final a = String.fromCharCode(l.first.runes.first);
  final b = l.length > 1 ? String.fromCharCode(l[1].runes.first) : '';
  return (a + b).toUpperCase();
}

/// Round avatar with a gradient and initials (or an [icon]).
class ColorAvatar extends StatelessWidget {
  const ColorAvatar({
    super.key,
    required this.seed,
    this.name,
    this.icon,
    this.size = 48,
  });

  final String seed;
  final String? name;
  final IconData? icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (a, b) = _palette[_hash(seed) % _palette.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [a, b],
        ),
      ),
      child: icon != null
          ? Icon(icon, color: Colors.white, size: size * 0.5)
          : Text(
              initialsOf(name ?? seed),
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: size * 0.38,
              ),
            ),
    );
  }
}
