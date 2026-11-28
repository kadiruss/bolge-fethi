import 'package:latlong2/latlong.dart';

import '../geo/cell_grid.dart';

/// Konum servisinden gelen tek bir ölçüm.
class GpsSample {
  const GpsSample(this.position, this.time, {this.accuracyMeters = 5});

  final LatLng position;
  final DateTime time;
  final double accuracyMeters;
}

/// Bir ölçüm işlendikten sonraki sonuç.
enum SampleResult {
  /// Kabul edildi, mesafe ve hücreler sayıldı.
  accepted,

  /// İlk nokta: başlangıç olarak kaydedildi.
  started,

  /// GPS doğruluğu kötü, yok sayıldı.
  inaccurate,

  /// Önceki noktaya çok yakın (GPS titremesi), yok sayıldı.
  jitter,

  /// Hız insan sınırının üstünde (araç?): mesafe ve hücre sayılmadı.
  tooFast,
}

/// Gizli bölge (ev, iş vb.). İçindeki hücreler asla fethedilmez/yayınlanmaz.
class PrivacyZone {
  const PrivacyZone(this.center, {this.radiusMeters = 250});

  final LatLng center;
  final double radiusMeters;

  bool contains(LatLng p) =>
      CellGrid.haversineMeters(center, p) <= radiusMeters;
}

/// Bir koşu sırasında GPS noktalarını filtreler, mesafeyi ve geçilen
/// hücreleri hesaplar. Platformdan bağımsızdır; tamamen test edilebilir.
class RunTracker {
  RunTracker({
    this.maxAccuracyMeters = 35,
    this.minMoveMeters = 4,
    this.maxSpeedKmh = 30,
    List<PrivacyZone> privacyZones = const [],
  }) : _privacyZones = List.unmodifiable(privacyZones);

  final double maxAccuracyMeters;
  final double minMoveMeters;

  /// Bisiklet dahil kabul edilen azami hız. Üstü hile/araç sayılır.
  final double maxSpeedKmh;
  final List<PrivacyZone> _privacyZones;

  final List<LatLng> _path = [];
  final Set<CellId> _visited = {};
  GpsSample? _last;
  DateTime? _startedAt;
  double _distance = 0;
  int _tooFastStreak = 0;

  List<LatLng> get path => List.unmodifiable(_path);
  Set<CellId> get visitedCells => Set.unmodifiable(_visited);
  double get distanceMeters => _distance;
  DateTime? get startedAt => _startedAt;

  /// Art arda 3+ hızlı ölçüm: kullanıcı büyük ihtimalle araçta.
  bool get vehicleSuspected => _tooFastStreak >= 3;

  /// Ölçümü işler. Bu koşuda ilk kez girilen hücreler [newlyEntered]'a eklenir.
  SampleResult add(GpsSample s, {List<CellId>? newlyEntered}) {
    if (s.accuracyMeters > maxAccuracyMeters) return SampleResult.inaccurate;

    final last = _last;
    if (last == null) {
      _last = s;
      _startedAt = s.time;
      _path.add(s.position);
      _visit([CellGrid.cellAt(s.position)], newlyEntered);
      return SampleResult.started;
    }

    final meters = CellGrid.haversineMeters(last.position, s.position);
    if (meters < minMoveMeters) return SampleResult.jitter;

    final seconds = s.time.difference(last.time).inMilliseconds / 1000;
    final kmh = seconds <= 0 ? double.infinity : meters / seconds * 3.6;
    _last = s;

    if (kmh > maxSpeedKmh) {
      _tooFastStreak++;
      // Yolu kopar: araçla gidilen kısım çizilmez, sonra kaldığı yerden devam.
      return SampleResult.tooFast;
    }
    _tooFastStreak = 0;
    _distance += meters;
    _path.add(s.position);
    _visit(CellGrid.cellsAlongSegment(last.position, s.position), newlyEntered);
    return SampleResult.accepted;
  }

  void _visit(List<CellId> cells, List<CellId>? out) {
    for (final c in cells) {
      if (_privacyZones.any((z) => z.contains(c.center))) continue;
      if (_visited.add(c)) out?.add(c);
    }
  }
}
