import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/geo/cell_grid.dart';
import '../core/models/models.dart';
import '../core/run/run_tracker.dart';
import '../data/game_repository.dart';
import '../data/local_game_repository.dart';
import '../services/location_service.dart';
import '../services/motion_service.dart';

/// Ücretsiz renkler.
const freeColors = <int>[
  0xFF1E88E5,
  0xFF43A047,
  0xFFE53935,
  0xFFFB8C00,
  0xFF8E24AA,
  0xFF00ACC1,
];

/// Pro'ya özel renkler.
const proColors = <int>[
  0xFFFFD600,
  0xFFD81B60,
  0xFF3949AB,
  0xFF00897B,
  0xFF6D4C41,
  0xFF546E7A,
  0xFFC0CA33,
  0xFFFF7043,
  0xFF5E35B1,
  0xFF00E5FF,
  0xFF76FF03,
  0xFF212121,
];

/// Koşu sırasında ekranda gösterilen olay (ör. "Rüzgar Koşucu'dan hücre aldın").
class CaptureEvent {
  const CaptureEvent(this.fromName, this.count);
  final String fromName;
  final int count;
}

/// Oyunun tüm durumu. UI bunu dinler.
class GameController extends ChangeNotifier {
  GameController({
    required this.repo,
    required this.location,
    this.motion,
    SharedPreferences? prefs,
  }) : _prefsOverride = prefs;

  final GameRepository repo;
  final LocationService location;

  /// Araç tespiti için hareket/adım (null: yalnızca ortalama hız).
  final MotionService? motion;
  final List<StreamSubscription<Object?>> _motionSubs = [];

  /// Son ölçüm sahte konumdu (arayüz uyarısı için).
  bool mockDetected = false;
  final SharedPreferences? _prefsOverride;

  static const _kPrivacyLat = 'privacy.lat';
  static const _kPrivacyLng = 'privacy.lng';
  static const _flushEvery = 10;

  String? uid;
  Player? player;
  bool loading = true;
  String? error;
  LatLng? myPosition;
  LocationAccess? locationAccess;
  PrivacyZone? privacyZone;

  // Harita verisi
  Map<String, CellOwnership> _remoteCells = {};
  final Map<String, CellOwnership> _pendingCells = {};

  // DESIGN §14: sunucuya gönderilecek rota noktaları.
  final List<PathPoint> _pendingPath = [];
  bool _gapNext = false;
  bool _flushing = false;
  DateTime? _runStartedAt;
  Timer? _flushTimer;
  static const _flushInterval = Duration(seconds: 30);
  static const _maxChunk = 200;

  /// Sunucunun bildirdiği araç soğuması (istemci tespit etmese de).
  DateTime? serverCooldownUntil;

  /// İstemci veya sunucu araç soğumasından kalan süre.
  Duration vehicleCooldownRemaining(DateTime now) {
    final local = _tracker?.cooldownRemaining(now) ?? Duration.zero;
    final until = serverCooldownUntil;
    final server = until == null || !now.isBefore(until)
        ? Duration.zero
        : until.difference(now);
    return local > server ? local : server;
  }

  StreamSubscription<Map<String, CellOwnership>>? _cellsSub;
  Set<String> _watchedRegions = {};
  Set<String> _visibleRegions = {};

  // Koşu durumu
  RunTracker? _tracker;
  StreamSubscription<GpsSample>? _runSub;
  Timer? _clock;
  bool simulating = false;
  int runNewCells = 0;
  int runCapturedCells = 0;
  final _captureEvents = StreamController<CaptureEvent>.broadcast();

  bool get needsProfile => !loading && player == null;
  bool get isPro => player?.isPro ?? false;
  bool get isRunning => _tracker != null;
  RunTracker? get tracker => _tracker;
  Stream<CaptureEvent> get captureEvents => _captureEvents.stream;
  List<int> get availableColors =>
      isPro ? [...freeColors, ...proColors] : freeColors;

  Duration get runElapsed {
    final start = _tracker?.startedAt;
    return start == null ? Duration.zero : DateTime.now().difference(start);
  }

  /// Ekrandaki hücreler (sunucu + henüz gönderilmemiş yerel fetihler).
  Map<String, CellOwnership> get cells => {..._remoteCells, ..._pendingCells};

  Future<SharedPreferences> get _prefs async =>
      _prefsOverride ?? await SharedPreferences.getInstance();

  Future<void> init() async {
    try {
      uid = await repo.signIn();
      player = await repo.loadPlayer(uid!);
      final prefs = await _prefs;
      final lat = prefs.getDouble(_kPrivacyLat);
      final lng = prefs.getDouble(_kPrivacyLng);
      if (lat != null && lng != null) {
        privacyZone = PrivacyZone(LatLng(lat, lng));
      }
    } catch (e) {
      error = 'Bağlantı kurulamadı: $e';
    }
    loading = false;
    notifyListeners();
  }

  Future<void> createProfile(String name, int color) async {
    final p = (player ?? Player(uid: uid!, name: name, color: color)).copyWith(
      name: name.trim(),
      color: color,
    );
    await repo.savePlayer(p);
    player = p;
    notifyListeners();
  }

  /// Konum izni ister ve haritayı oyuncunun konumuna getirir.
  Future<LatLng?> locate() async {
    locationAccess = await location.ensurePermission();
    if (locationAccess == LocationAccess.granted) {
      myPosition = await location.currentPosition() ?? myPosition;
    }
    final pos = myPosition;
    if (pos != null && repo is LocalGameRepository) {
      await (repo as LocalGameRepository).seedRivalsAround(
        CellGrid.cellAt(pos),
      );
    }
    _updateWatch();
    notifyListeners();
    return pos;
  }

  /// Harita hareket ettikçe çağrılır.
  void setVisibleBounds(double south, double west, double north, double east) {
    final regions = CellGrid.regionsInBounds(
      south: south,
      west: west,
      north: north,
      east: east,
    );
    // Çok uzaklaşınca (yüzlerce bölge) yükleme yapma; harita "yakınlaş" der.
    _visibleRegions = regions.length > 60 ? {} : regions.toSet();
    _updateWatch();
  }

  bool get zoomedOutTooFar => _visibleRegions.isEmpty;

  void _updateWatch() {
    final wanted = {..._visibleRegions};
    final pos = myPosition;
    if (pos != null) {
      // Koşu sırasında oyuncunun çevresi her zaman izlenir.
      final c = CellGrid.cellAt(pos);
      const d = CellGrid.cellsPerRegion;
      for (final dr in [-d, 0, d]) {
        for (final dc in [-d, 0, d]) {
          wanted.add(CellId(c.row + dr, c.col + dc).region);
        }
      }
    }
    if (setEquals(wanted, _watchedRegions)) return;
    _watchedRegions = wanted;
    _cellsSub?.cancel();
    _cellsSub = repo
        .watchRegions(wanted.toList())
        .listen(
          (m) {
            _remoteCells = m;
            notifyListeners();
          },
          onError: (Object e) {
            error = 'Harita verisi alınamadı: $e';
            notifyListeners();
          },
        );
  }

  // ---------------- Koşu ----------------

  Future<bool> startRun({bool simulate = false}) async {
    if (isRunning || player == null) return false;
    if (!simulate) {
      locationAccess = await location.ensurePermission();
      if (locationAccess != LocationAccess.granted) {
        notifyListeners();
        return false;
      }
    }
    final start = myPosition ?? await location.currentPosition();
    if (simulate && start == null) return false;

    simulating = simulate;
    runNewCells = 0;
    runCapturedCells = 0;
    _pendingPath.clear();
    _gapNext = false;
    _runStartedAt = null;
    _flushTimer?.cancel();
    _flushTimer = Timer.periodic(_flushInterval, (_) => unawaited(_flush()));
    _tracker = RunTracker(privacyZones: [?privacyZone]);
    final stream = simulate
        ? SimulatedWalk(start!).stream()
        : location.runStream();
    mockDetected = false;
    final m = motion;
    if (!simulate && m != null && await m.ensurePermission()) {
      _motionSubs
        ..add(m.motions().listen((h) => _tracker?.addMotion(h)))
        ..add(m.steps().listen((s) => _tracker?.addSteps(s.$1, s.$2)));
    }
    _runSub = stream.listen(
      _onSample,
      onError: (Object e) {
        error = 'GPS hatası: $e';
        notifyListeners();
      },
    );
    _clock = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
    notifyListeners();
    return true;
  }

  void _onSample(GpsSample s) {
    final tracker = _tracker;
    final me = player;
    if (tracker == null || me == null) return;
    final entered = <CellId>[];
    final result = tracker.add(s, newlyEntered: entered);
    mockDetected = result == SampleResult.mocked;
    _runStartedAt ??= tracker.startedAt;
    // Sunucuya yalnızca kabul edilen ve gizli bölge DIŞINDAKİ noktalar gider;
    // atlanan kısım "boşluk" olarak işaretlenir (araya hücre çizilmez).
    final countable =
        result == SampleResult.accepted || result == SampleResult.started;
    final private = privacyZone?.contains(s.position) ?? false;
    if (countable && !private) {
      _pendingPath.add(
        PathPoint(
          s.position,
          s.time,
          accuracyMeters: s.accuracyMeters,
          gap: _gapNext,
        ),
      );
      _gapNext = false;
    } else if (result != SampleResult.jitter &&
        result != SampleResult.inaccurate) {
      _gapNext = true;
    }
    if (result == SampleResult.accepted ||
        result == SampleResult.started ||
        result == SampleResult.vehicleCooldown ||
        result == SampleResult.tooFast) {
      myPosition = s.position;
    }
    final stolenFrom = <String, int>{};
    for (final c in entered) {
      final prev = cells[c.id];
      if (prev?.ownerId == me.uid) continue;
      if (prev == null) {
        runNewCells++;
      } else {
        runCapturedCells++;
        stolenFrom[prev.ownerName] = (stolenFrom[prev.ownerName] ?? 0) + 1;
      }
      _pendingCells[c.id] = CellOwnership(
        cellId: c.id,
        ownerId: me.uid,
        ownerName: me.name,
        color: me.color,
        capturedAt: s.time,
      );
    }
    stolenFrom.forEach((name, n) => _captureEvents.add(CaptureEvent(name, n)));
    if (_pendingPath.length >= _flushEvery) unawaited(_flush());
    _updateWatch();
    notifyListeners();
  }

  /// Bekleyen rota noktalarını sunucuya gönderir (DESIGN §14). Hücreleri ve
  /// puanı sunucu hesaplar; yerel katman yalnızca anlık görüntü içindir.
  Future<void> _flush() async {
    final me = player;
    final started = _runStartedAt;
    if (_flushing || me == null || started == null || _pendingPath.isEmpty) {
      return;
    }
    _flushing = true;
    final batch = _pendingPath.take(_maxChunk).toList();
    final overlay = Map.of(_pendingCells);
    try {
      final r = await repo.submitRunPath(
        me,
        started.millisecondsSinceEpoch.toString(),
        batch,
      );
      _pendingPath.removeRange(0, batch.length);
      for (final id in overlay.keys) {
        if (_pendingCells[id] == overlay[id]) _pendingCells.remove(id);
      }
      if (r.vehicleCooldownUntil != null) {
        // Sunucu araç dedi: yerel tahmini gösterme, sunucu akışı doğruyu getirir.
        serverCooldownUntil = r.vehicleCooldownUntil;
      } else {
        _remoteCells = {..._remoteCells, ...overlay};
      }
      notifyListeners();
    } catch (e) {
      // Çevrimdışıysa bir sonraki denemede tekrar gönderilir
      // (sunucu 15 dk'dan eski noktaları kabul etmez).
      debugPrint('Rota gönderilemedi: $e');
    } finally {
      _flushing = false;
    }
  }

  /// Koşuyu bitirir ve özetini döner (hiç hareket yoksa null).
  Future<RunSummary?> stopRun() async {
    final tracker = _tracker;
    if (tracker == null) return null;
    await _runSub?.cancel();
    _clock?.cancel();
    await _cancelMotion();
    _runSub = null;
    _clock = null;
    _tracker = null;
    simulating = false;
    _flushTimer?.cancel();
    _flushTimer = null;
    // Kalan noktaları gönder (önceki gönderim sürüyorsa onu bekle).
    for (var i = 0; i < 20 && (_flushing || _pendingPath.isNotEmpty); i++) {
      if (_flushing) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        continue;
      }
      final before = _pendingPath.length;
      await _flush();
      if (_pendingPath.length == before) break; // ağ hatası: vazgeç
    }

    final started = tracker.startedAt;
    RunSummary? summary;
    if (started != null && tracker.path.length > 1) {
      summary = RunSummary(
        // Sunucudaki rota durumuyla aynı kimlik (submitRunPath runId).
        id: (_runStartedAt ?? started).millisecondsSinceEpoch.toString(),
        startedAt: started,
        duration: DateTime.now().difference(started),
        distanceMeters: tracker.distanceMeters,
        newCells: runNewCells,
        capturedCells: runCapturedCells,
        path: tracker.path,
      );
      try {
        await repo.saveRun(uid!, summary);
      } catch (e) {
        debugPrint('Koşu kaydedilemedi: $e');
      }
    }
    await refreshPlayer();
    notifyListeners();
    return summary;
  }

  Future<void> refreshPlayer() async {
    final id = uid;
    if (id == null) return;
    try {
      player = await repo.loadPlayer(id) ?? player;
    } catch (_) {}
    notifyListeners();
  }

  // ---------------- Ayarlar ----------------

  /// Bulunulan konumu gizli bölge yapar (ev konumu herkese görünmesin).
  Future<void> setPrivacyZoneHere() async {
    final pos = myPosition ?? await location.currentPosition();
    if (pos == null) return;
    privacyZone = PrivacyZone(pos);
    final prefs = await _prefs;
    await prefs.setDouble(_kPrivacyLat, pos.latitude);
    await prefs.setDouble(_kPrivacyLng, pos.longitude);
    notifyListeners();
  }

  Future<void> clearPrivacyZone() async {
    privacyZone = null;
    final prefs = await _prefs;
    await prefs.remove(_kPrivacyLat);
    await prefs.remove(_kPrivacyLng);
    notifyListeners();
  }

  void applyProStatus(bool pro) {
    final p = player;
    if (p == null || p.isPro == pro) return;
    player = p.copyWith(isPro: pro);
    notifyListeners();
  }

  Future<List<Player>> leaderboard() =>
      repo.weeklyLeaderboard(isoWeekKey(DateTime.now()));

  Future<List<RunSummary>> runHistory() => repo.loadRuns(uid!);

  Future<void> _cancelMotion() async {
    for (final sub in _motionSubs) {
      await sub.cancel();
    }
    _motionSubs.clear();
  }

  @override
  void dispose() {
    _cellsSub?.cancel();
    _runSub?.cancel();
    _clock?.cancel();
    _flushTimer?.cancel();
    _cancelMotion();
    _captureEvents.close();
    super.dispose();
  }
}
