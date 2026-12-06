import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

String fmtBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1 << 20) return '${(n / 1024).toStringAsFixed(1)} KB';
  if (n < 1 << 30) return '${(n / (1 << 20)).toStringAsFixed(1)} MB';
  return '${(n / (1 << 30)).toStringAsFixed(2)} GB';
}

String fmtTime(BuildContext context, int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final loc = Localizations.localeOf(context).toLanguageTag();
  if (t.year == now.year && t.month == now.month && t.day == now.day) {
    return DateFormat.Hm(loc).format(t);
  }
  return DateFormat('d MMM, HH:mm', loc).format(t);
}

String shortId(String id) => id.length > 8 ? id.substring(0, 8) : id;
