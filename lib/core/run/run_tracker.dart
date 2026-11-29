import 'package:latlong2/latlong.dart';

import '../geo/cell_grid.dart';

/// Konum servisinden gelen tek bir ölçüm.
class GpsSample {
  const GpsSample(
    this.position,
    this.time, {
    this.accuracyMeters = 5,
    this.isMocked = false,
  });

  final LatLng position;
  final DateTime time;
  final double accuracyMeters;

  /// Android "sahte konum" uygulamasından mı geldi?
  final bool isMocked;
}

/// Sunucuya gönderilen rota noktası (DESIGN §14). [gap]: önceki noktayla
/// arasına hücre çizilmez (gizli bölge veya araç soğuması boşluğu).
class PathPoint {
  const PathPoint(
    this.position,
    this.time, {
    this.accuracyMeters = 5,
    this.gap = false,
  });

  final LatLng position;
  final DateTime time;
  final double accuracyMeters;
  final bool gap;

  Map<String, dynamic> toMap() => {
    'lat': position.latitude,
    'lng': position.longitude,
    't': time.millisecondsSinceEpoch,
    'acc': accuracyMeters,
    if (gap) 'gap': true,
  };
}

/// Telefonun hareket algılamasından (Activity Recognition) gelen ipucu.
enum MotionKind { inVehicle, onBicycle, onFoot, still, unknown }

class MotionHint {
  const MotionHint(this.kind, this.confidence, this.time);

  final MotionKind kind;

  /// 0-100
  final int confidence;
  final DateTime time;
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

  /// Bu ölçümle araç tespit edildi; soğuma başladı.
  tooFast,

  /// Araç soğuması sürüyor; mesafe ve hücre sayılmadı.
  vehicleCooldown,

  /// Sahte konum uygulaması: reddedildi.
  mocked,
}

/// Neden araç sayıldık? (Arayüzde açıklama için.)
enum VehicleReason { averageSpeed, activityRecognition, noSteps }

/// Gizli bölge (ev, iş vb.). İçindeki hücreler asla fethedilmez/yayınlanmaz.
class PrivacyZone {
  const PrivacyZone(this.center, {this.radiusMeters = 250});

  final LatLng center;
  final double radiusMeters;

  bool contains(LatLng p) =>
      CellGrid.haversineMeters(center, p) <= radiusMeters;
}

/// Bir koşu sırasında GPS noktalarını filtreler, mesafeyi ve geçilen
/// hücreleri hesaplar, araç kullanımını engeller (DESIGN.md §13).
/// Platformdan bağımsızdır; tamamen test edilebilir.
class RunTracker {
  RunTracker({
    this.maxAccuracyMeters = 35,
    this.minMoveMeters = 4,
    this.maxAvgSpeedKmh = 30,
    this.blatantSpeedKmh = 50,
    this.window = const Duration(seconds: 60),
    this.minWindowSpan = const Duration(seconds: 15),
    this.vehicleCooldown = const Duration(minutes: 10),
    this.vehicleConfidence = 75,
    this.noStepsMinMeters = 150,
    List<PrivacyZone> privacyZones = const [],
  }) : _privacyZones = List.unmodifiable(privacyZones);

  final double maxAccuracyMeters;
  final double minMoveMeters;

  /// Kayan pencerenin izin verilen azami ortalama hızı.
  final double maxAvgSpeedKmh;

  /// Pencere henüz kısa iken tek parçada bu hız aşılırsa hemen araç sayılır.
  final double blatantSpeedKmh;
  final Duration window;
  final Duration minWindowSpan;
  final Duration vehicleCooldown;
  final int vehicleConfidence;

  /// Pencerede bu kadar hareket edip hiç adım atılmamışsa araç şüphesi.
  final double noStepsMinMeters;
  final List<PrivacyZone> _privacyZones;

  final List<LatLng> _path = [];
  final Set<CellId> _visited = {};
  final List<GpsSample> _window = [];
  GpsSample? _last;
  DateTime? _startedAt;
  double _distance = 0;

  DateTime? _cooldownUntil;
  VehicleReason? lastVehicleReason;
  MotionHint? _lastMotion;
  final List<(DateTime, int)> _steps = [];

  List<LatLng> get path => List.unmodifiable(_path);
  Set<CellId> get visitedCells => Set.unmodifiable(_visited);
  double get distanceMeters => _distance;
  DateTime? get startedAt => _startedAt;

  /// Araç soğuması aktif mi ([now] verilmezse son ölçüm zamanı)?
  bool inCooldown([DateTime? now]) {
    final until = _cooldownUntil;
    final t = now ?? _last?.time;
    return until != null && t != null && t.isBefore(until);
  }

  /// Soğumanın bitmesine kalan süre (yoksa sıfır).
  Duration cooldownRemaining(DateTime now) {
    final until = _cooldownUntil;
    if (until == null || !now.isBefore(until)) return Duration.zero;
    return until.difference(now);
  }

  /// Eski API ile uyum: araç şüphesi = soğuma aktif.
  bool get vehicleSuspected => inCooldown();

  /// Son 60 sn'lik pencerenin ortalama hızı (km/s); veri azsa null.
  double? averageSpeedKmh() {
    if (_window.length < 2) return null;
    final span = _window.last.time.difference(_window.first.time);
    if (span < minWindowSpan) return null;
    return _windowMeters() / span.inMilliseconds * 3600;
  }

  /// Hareket algılama ipucu (Activity Recognition).
  void addMotion(MotionHint h) {
    _lastMotion = h;
    if (h.kind == MotionKind.inVehicle && h.confidence >= vehicleConfidence) {
      _startCooldown(h.time, VehicleReason.activityRecognition);
    }
  }

  /// Adım sayacı (önyüklemeden beri toplam adım).
  void addSteps(int totalSteps, DateTime time) {
    _steps.add((time, totalSteps));
    _steps.removeWhere((s) => time.difference(s.$1) > window * 2);
  }

  /// Ölçümü işler. Bu koşuda ilk kez girilen hücreler [newlyEntered]'a eklenir.
  SampleResult add(GpsSample s, {List<CellId>? newlyEntered}) {
    if (s.isMocked) return SampleResult.mocked;
    if (s.accuracyMeters > maxAccuracyMeters) return SampleResult.inaccurate;

    final last = _last;
    if (last == null) {
      _last = s;
      _startedAt = s.time;
      _window.add(s);
      if (inCooldown(s.time)) return SampleResult.vehicleCooldown;
      _path.add(s.position);
      _visit([CellGrid.cellAt(s.position)], newlyEntered);
      return SampleResult.started;
    }

    final meters = CellGrid.haversineMeters(last.position, s.position);
    if (meters < minMoveMeters) return SampleResult.jitter;

    _window.add(s);
    _window.removeWhere((w) => s.time.difference(w.time) > window);
    _last = s;

    final detected = _detectVehicle(last, s, meters);
    if (detected != null) {
      final wasCooling = inCooldown(s.time);
      _startCooldown(s.time, detected);
      return wasCooling ? SampleResult.vehicleCooldown : SampleResult.tooFast;
    }
    if (inCooldown(s.time)) {
      // Araç yolu çizilmez; soğuma bitince kaldığı yerden devam edilir.
      return SampleResult.vehicleCooldown;
    }

    _distance += meters;
    _path.add(s.position);
    _visit(CellGrid.cellsAlongSegment(last.position, s.position), newlyEntered);
    return SampleResult.accepted;
  }

  VehicleReason? _detectVehicle(GpsSample a, GpsSample b, double meters) {
    final avg = averageSpeedKmh();
    if (avg != null) {
      if (avg > maxAvgSpeedKmh) return VehicleReason.averageSpeed;
    } else {
      final secs = b.time.difference(a.time).inMilliseconds / 1000;
      final kmh = secs <= 0 ? double.infinity : meters / secs * 3.6;
      if (kmh > blatantSpeedKmh) return VehicleReason.averageSpeed;
    }
    if (_noStepsWhileMoving(b.time)) return VehicleReason.noSteps;
    return null;
  }

  /// Pencerede ≥150 m gidildi ama adım sayacı hiç artmadı (bisiklet hariç).
  bool _noStepsWhileMoving(DateTime now) {
    if (_steps.length < 2) return false; // adım sayacı yok/izin verilmemiş
    if (_lastMotion?.kind == MotionKind.onBicycle) return false;
    final span = _window.last.time.difference(_window.first.time);
    if (span < window * 0.75) return false;
    if (_windowMeters() < noStepsMinMeters) return false;
    final from = _window.first.time;
    final inRange = _steps.where((s) => !s.$1.isBefore(from)).toList();
    if (inRange.length < 2) return false;
    return inRange.last.$2 - inRange.first.$2 == 0;
  }

  double _windowMeters() {
    var m = 0.0;
    for (var i = 1; i < _window.length; i++) {
      m += CellGrid.haversineMeters(
        _window[i - 1].position,
        _window[i].position,
      );
    }
    return m;
  }

  void _startCooldown(DateTime t, VehicleReason reason) {
    lastVehicleReason = reason;
    final until = t.add(vehicleCooldown);
    if (_cooldownUntil == null || until.isAfter(_cooldownUntil!)) {
      _cooldownUntil = until;
    }
    // Araç penceresi temizlenir: yürümeye başlayınca eski hızlar sayılmasın.
    _window
      ..clear()
      ..addAll([?_last]);
  }

  void _visit(List<CellId> cells, List<CellId>? out) {
    for (final c in cells) {
      if (_privacyZones.any((z) => z.contains(c.center))) continue;
      if (_visited.add(c)) out?.add(c);
    }
  }
}
