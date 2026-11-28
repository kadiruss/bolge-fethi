import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Dünyayı sabit boyutlu hücrelere bölen ızgara.
///
/// Hücreler enlem/boylam derecesiyle tanımlanır, böylece her cihaz aynı
/// konum için aynı hücre kimliğini hesaplar. Türkiye enlemlerinde (~36-42°)
/// bir hücre yaklaşık 44 m x 42 m'dir.
class CellGrid {
  const CellGrid._();

  /// Hücre yüksekliği (derece enlem). ~44 m.
  static const double latStep = 0.0004;

  /// Hücre genişliği (derece boylam). 41° enlemde ~42 m.
  static const double lngStep = 0.0005;

  /// Bir bölge (Firestore sorgu parçası) kaç hücre kenarı içerir. ~1.1 km.
  static const int cellsPerRegion = 25;

  static CellId cellAt(LatLng p) =>
      CellId((p.latitude / latStep).floor(), (p.longitude / lngStep).floor());

  /// [a] ile [b] arasındaki doğru parçasının geçtiği tüm hücreler (sıralı).
  static List<CellId> cellsAlongSegment(LatLng a, LatLng b) {
    final meters = haversineMeters(a, b);
    // Hücre kenarının üçte biri aralıklarla örnekle: köşeden geçişler kaçmaz.
    final steps = math.max(1, (meters / 12).ceil());
    final result = <CellId>[];
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final cell = cellAt(
        LatLng(
          a.latitude + (b.latitude - a.latitude) * t,
          a.longitude + (b.longitude - a.longitude) * t,
        ),
      );
      if (result.isEmpty || result.last != cell) result.add(cell);
    }
    return result;
  }

  /// Görünen harita alanını kaplayan bölge anahtarları.
  static List<String> regionsInBounds({
    required double south,
    required double west,
    required double north,
    required double east,
  }) {
    final sw = cellAt(LatLng(south, west));
    final ne = cellAt(LatLng(north, east));
    final r0 = _floorDiv(sw.row, cellsPerRegion);
    final r1 = _floorDiv(ne.row, cellsPerRegion);
    final c0 = _floorDiv(sw.col, cellsPerRegion);
    final c1 = _floorDiv(ne.col, cellsPerRegion);
    return [
      for (var r = r0; r <= r1; r++)
        for (var c = c0; c <= c1; c++) '$r:$c',
    ];
  }

  static double haversineMeters(LatLng a, LatLng b) {
    const earthRadius = 6371000.0;
    final dLat = _rad(b.latitude - a.latitude);
    final dLng = _rad(b.longitude - a.longitude);
    final h =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(_rad(a.latitude)) *
            math.cos(_rad(b.latitude)) *
            math.pow(math.sin(dLng / 2), 2);
    return 2 * earthRadius * math.asin(math.sqrt(h));
  }

  static double _rad(double deg) => deg * math.pi / 180;

  static int _floorDiv(int a, int b) => (a / b).floor();
}

/// Izgaradaki tek bir hücre.
class CellId {
  const CellId(this.row, this.col);

  final int row;
  final int col;

  factory CellId.parse(String id) {
    final parts = id.split(':');
    return CellId(int.parse(parts[0]), int.parse(parts[1]));
  }

  String get id => '$row:$col';

  /// Firestore'da görünür alan sorgusu için kullanılan bölge anahtarı.
  String get region =>
      '${CellGrid._floorDiv(row, CellGrid.cellsPerRegion)}:'
      '${CellGrid._floorDiv(col, CellGrid.cellsPerRegion)}';

  LatLng get center =>
      LatLng((row + 0.5) * CellGrid.latStep, (col + 0.5) * CellGrid.lngStep);

  /// Haritada çizmek için köşe noktaları (saat yönünde).
  List<LatLng> get corners {
    final s = row * CellGrid.latStep;
    final w = col * CellGrid.lngStep;
    final n = s + CellGrid.latStep;
    final e = w + CellGrid.lngStep;
    return [LatLng(s, w), LatLng(n, w), LatLng(n, e), LatLng(s, e)];
  }

  @override
  bool operator ==(Object other) =>
      other is CellId && other.row == row && other.col == col;

  @override
  int get hashCode => Object.hash(row, col);

  @override
  String toString() => 'CellId($id)';
}
