import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

final _coinFormat = NumberFormat('#,###', 'tr');

/// 1240 → "1.240"
String formatCoins(int coins) => coins == 0 ? '0' : _coinFormat.format(coins);

/// 320 → "320 m", 1250 → "1,3 km"
String formatDistance(double meters) => meters < 1000
    ? '${meters.round()} m'
    : '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';

/// Kalan süre: "12:05" (dk:sn) veya "1 sa 05 dk".
String formatCountdown(Duration d) {
  if (d.isNegative) d = Duration.zero;
  if (d.inHours > 0) {
    return '${d.inHours} sa ${d.inMinutes.remainder(60).toString().padLeft(2, '0')} dk';
  }
  final m = d.inMinutes.toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Sunucu/istemci hatasını kullanıcıya gösterilecek kısa metne çevirir.
String friendlyError(Object e) {
  String? message;
  try {
    // FirebaseFunctionsException, FirebaseException vb. `message` taşır.
    final m = (e as dynamic).message;
    if (m is String && m.isNotEmpty) message = m;
  } catch (_) {}
  message ??= e.toString();
  if (e is UnimplementedError) return 'Bu özellik henüz hazır değil.';
  return message.replaceFirst(RegExp(r'^(Exception|Bad state): '), '');
}

void showSnack(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)),
    );
}
