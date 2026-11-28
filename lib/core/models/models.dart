import 'package:latlong2/latlong.dart';

/// Oyuncu profili.
class Player {
  const Player({
    required this.uid,
    required this.name,
    required this.color,
    this.isPro = false,
    this.totalCells = 0,
    this.weeklyCells = 0,
    this.weekKey = '',
    this.totalDistanceMeters = 0,
  });

  final String uid;
  final String name;

  /// ARGB renk değeri (0xFFRRGGBB).
  final int color;
  final bool isPro;

  /// Şu an sahip olunan hücre sayısı.
  final int totalCells;

  /// [weekKey] haftasında fethedilen hücre sayısı.
  final int weeklyCells;
  final String weekKey;
  final double totalDistanceMeters;

  /// Bu haftanın puanı; kayıt eski haftaya aitse 0.
  int weeklyScore(String currentWeek) =>
      weekKey == currentWeek ? weeklyCells : 0;

  Player copyWith({
    String? name,
    int? color,
    bool? isPro,
    int? totalCells,
    int? weeklyCells,
    String? weekKey,
    double? totalDistanceMeters,
  }) => Player(
    uid: uid,
    name: name ?? this.name,
    color: color ?? this.color,
    isPro: isPro ?? this.isPro,
    totalCells: totalCells ?? this.totalCells,
    weeklyCells: weeklyCells ?? this.weeklyCells,
    weekKey: weekKey ?? this.weekKey,
    totalDistanceMeters: totalDistanceMeters ?? this.totalDistanceMeters,
  );

  Map<String, dynamic> toMap() => {
    'name': name,
    'color': color,
    'isPro': isPro,
    'totalCells': totalCells,
    'weeklyCells': weeklyCells,
    'weekKey': weekKey,
    'totalDistanceMeters': totalDistanceMeters,
  };

  factory Player.fromMap(String uid, Map<String, dynamic> m) => Player(
    uid: uid,
    name: m['name'] as String? ?? 'Fatih',
    color: (m['color'] as num?)?.toInt() ?? 0xFF1E88E5,
    isPro: m['isPro'] as bool? ?? false,
    totalCells: (m['totalCells'] as num?)?.toInt() ?? 0,
    weeklyCells: (m['weeklyCells'] as num?)?.toInt() ?? 0,
    weekKey: m['weekKey'] as String? ?? '',
    totalDistanceMeters: (m['totalDistanceMeters'] as num?)?.toDouble() ?? 0,
  );
}

/// Bir hücrenin şu anki sahibi.
class CellOwnership {
  const CellOwnership({
    required this.cellId,
    required this.ownerId,
    required this.ownerName,
    required this.color,
    required this.capturedAt,
  });

  final String cellId;
  final String ownerId;
  final String ownerName;
  final int color;
  final DateTime capturedAt;

  Map<String, dynamic> toMap(String region) => {
    'ownerId': ownerId,
    'ownerName': ownerName,
    'color': color,
    'capturedAt': capturedAt.millisecondsSinceEpoch,
    'region': region,
  };

  factory CellOwnership.fromMap(String cellId, Map<String, dynamic> m) =>
      CellOwnership(
        cellId: cellId,
        ownerId: m['ownerId'] as String,
        ownerName: m['ownerName'] as String? ?? '',
        color: (m['color'] as num).toInt(),
        capturedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['capturedAt'] as num).toInt(),
        ),
      );
}

/// Tamamlanmış bir koşu/yürüyüş.
class RunSummary {
  const RunSummary({
    required this.id,
    required this.startedAt,
    required this.duration,
    required this.distanceMeters,
    required this.newCells,
    required this.capturedCells,
    required this.path,
  });

  final String id;
  final DateTime startedAt;
  final Duration duration;
  final double distanceMeters;

  /// Daha önce kimsenin olmayan, ilk kez boyanan hücreler.
  final int newCells;

  /// Başka oyunculardan ele geçirilen hücreler.
  final int capturedCells;
  final List<LatLng> path;

  int get totalCells => newCells + capturedCells;

  /// Ortalama tempo (dk/km). Mesafe çok kısaysa null.
  double? get paceMinPerKm => distanceMeters < 50
      ? null
      : duration.inSeconds / 60 / (distanceMeters / 1000);

  Map<String, dynamic> toMap() => {
    'startedAt': startedAt.millisecondsSinceEpoch,
    'durationSec': duration.inSeconds,
    'distanceMeters': distanceMeters,
    'newCells': newCells,
    'capturedCells': capturedCells,
    // Firestore iç içe dizi desteklemediği için düz liste: [lat,lng,lat,lng...]
    'path': [
      for (final p in path) ...[p.latitude, p.longitude],
    ],
  };

  factory RunSummary.fromMap(String id, Map<String, dynamic> m) {
    final flat = (m['path'] as List? ?? const [])
        .map((e) => (e as num).toDouble())
        .toList();
    return RunSummary(
      id: id,
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        (m['startedAt'] as num).toInt(),
      ),
      duration: Duration(seconds: (m['durationSec'] as num).toInt()),
      distanceMeters: (m['distanceMeters'] as num).toDouble(),
      newCells: (m['newCells'] as num?)?.toInt() ?? 0,
      capturedCells: (m['capturedCells'] as num?)?.toInt() ?? 0,
      path: [
        for (var i = 0; i + 1 < flat.length; i += 2)
          LatLng(flat[i], flat[i + 1]),
      ],
    );
  }
}

/// ISO-8601 hafta anahtarı, örn. "2026-W48". Haftalık sıralama bununla sıfırlanır.
String isoWeekKey(DateTime date) {
  final d = DateTime.utc(date.year, date.month, date.day);
  // Perşembe, ISO haftasının yılını belirler.
  final thursday = d.add(Duration(days: 4 - (d.weekday)));
  final firstDay = DateTime.utc(thursday.year, 1, 1);
  final week = (thursday.difference(firstDay).inDays / 7).floor() + 1;
  return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
}
