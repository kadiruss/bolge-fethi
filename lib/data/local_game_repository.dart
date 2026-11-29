import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/economy/rules.dart';
import '../core/economy/siege_engine.dart';
import '../core/geo/cell_grid.dart';
import '../core/models/models.dart';
import '../core/run/run_tracker.dart';
import 'game_repository.dart';

/// Firebase kurulmadan çalışan demo modu. Veriler cihazda saklanır ve
/// oyunu test edebilmek için ilk konumun çevresine rakip botlar yerleştirilir.
class LocalGameRepository extends GameRepository {
  LocalGameRepository({
    SharedPreferences? prefs,
    math.Random? random,
    DateTime Function()? clock,
  }) : _prefsOverride = prefs,
       _random = random ?? math.Random(),
       clock = clock ?? DateTime.now;

  /// Zaman kaynağı (testlerde sahte saat verilebilir).
  final DateTime Function() clock;

  static const _uid = 'local-player';
  static const _kPlayer = 'local.player';
  static const _kCells = 'local.cells';
  static const _kRuns = 'local.runs';
  static const _kSeeded = 'local.seeded';

  static const bots = [
    Player(uid: 'bot-1', name: 'Rüzgar Koşucu', color: 0xFFE53935),
    Player(uid: 'bot-2', name: 'Sabah Kartalı', color: 0xFF8E24AA),
    Player(uid: 'bot-3', name: 'Pedal Paşa', color: 0xFFFB8C00),
  ];

  // v2 anahtarları
  static const _kLandmarks = 'local.landmarks';
  static const _kLandmarksSeeded = 'local.landmarksSeeded';
  static const _kClans = 'local.clans';
  static const _kBlocked = 'local.blocked';
  static const _kReports = 'local.reports';
  static const _kRunReward = 'local.runReward';
  static const _kFcmToken = 'local.fcmToken';

  /// Demo bot klanı (davet kodu [demoClanInviteCode]).
  static const demoClanId = 'clan-ruz';
  static const demoClanInviteCode = 'DEMO01';
  static const demoClan = Clan(
    id: demoClanId,
    name: 'Rüzgar Takımı',
    tag: 'RÜZ',
    flag: FlagSpec(
      pattern: 'diagonal',
      colors: [0xFFE53935, 0xFFFFFFFF, 0xFF212121],
      emblem: 'wolf',
    ),
    leaderUid: 'bot-1',
    memberCount: 2,
    inviteCode: demoClanInviteCode,
  );

  final SharedPreferences? _prefsOverride;
  final math.Random _random;
  SharedPreferences? _prefs;

  final Map<String, CellOwnership> _cells = {};
  final _changes = StreamController<void>.broadcast();
  Player? _player;
  final List<RunSummary> _runs = [];

  // v2 durumu
  final _playerChanges = StreamController<void>.broadcast();
  final _landmarkChanges = StreamController<void>.broadcast();
  final Map<String, Landmark> _landmarks = {};

  /// clanId → {clan alanları..., 'members': {uid: katılmaMillis}}
  final Map<String, Map<String, dynamic>> _clans = {};
  final Set<String> _blocked = {};
  final List<String> _reports = [];
  Map<String, dynamic> _runReward = {};
  LatLng? _lastPos;
  DateTime? _lastPosAt;

  /// DESIGN §13: sunucudaki `vehicleCooldownUntil` karşılığı.
  DateTime? _vehicleCooldownUntil;
  Future<void>? _v2Loaded;
  late final SiegeEngine _siege = SiegeEngine(clock: clock);

  @override
  bool get isOnline => false;

  Future<SharedPreferences> get _p async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  @override
  Future<String> signIn() async {
    final prefs = await _p;
    final rawPlayer = prefs.getString(_kPlayer);
    if (rawPlayer != null) {
      _player = Player.fromMap(
        _uid,
        jsonDecode(rawPlayer) as Map<String, dynamic>,
      );
    }
    _cells.clear();
    _runs.clear();
    final rawCells = prefs.getString(_kCells);
    if (rawCells != null) {
      (jsonDecode(rawCells) as Map<String, dynamic>).forEach((k, v) {
        _cells[k] = CellOwnership.fromMap(k, v as Map<String, dynamic>);
      });
    }
    final rawRuns = prefs.getString(_kRuns);
    if (rawRuns != null) {
      final list = jsonDecode(rawRuns) as List;
      _runs.addAll([
        for (final r in list)
          RunSummary.fromMap(r['id'] as String, r as Map<String, dynamic>),
      ]);
    }
    await _ensureV2();
    return _uid;
  }

  @override
  Future<Player?> loadPlayer(String uid) async => _player;

  /// Profil kaydı. Firestore'daki gibi istemci yalnızca isim/renk yazar;
  /// altın, klan, fotoğraf gibi "sunucu" alanları korunur.
  @override
  Future<void> savePlayer(Player player) async {
    final current = _player;
    await _storePlayer(
      current == null
          ? player
          : current.copyWith(name: player.name, color: player.color),
    );
  }

  Future<void> _storePlayer(Player player) async {
    _player = player;
    await (await _p).setString(_kPlayer, jsonEncode(player.toMap()));
    _playerChanges.add(null);
  }

  /// DESIGN §12: sunucudaki `addScore` karşılığı (oyuncu + klanı, haftalık sıfırlama).
  Future<void> _addScore(int points) async {
    final me = _player;
    if (me == null || points <= 0) return;
    final week = isoWeekKey(clock());
    await _storePlayer(
      me.copyWith(
        score: me.score + points,
        weeklyPoints: me.weeklyPointsFor(week) + points,
        scoreWeek: week,
      ),
    );
    final clan = me.clanId == null ? null : _clans[me.clanId];
    if (clan != null) {
      final prev = clan['scoreWeek'] == week
          ? (clan['weeklyScore'] as num? ?? 0).toInt()
          : 0;
      clan['weeklyScore'] = prev + points;
      clan['scoreWeek'] = week;
      await _persistClans();
    }
  }

  /// Demo botlarının bu haftaki puanı: hücreleri + sahip oldukları yapılar.
  int _botWeeklyPoints(String uid) {
    final cells = _cells.values.where((o) => o.ownerId == uid).length;
    final lms = _landmarks.values.where((l) => l.ownerUid == uid);
    return cells +
        lms.fold<int>(
          0,
          (sum, l) =>
              sum +
              GameRules.capturePoints(
                l.tier,
                const CaptureRequirement(
                  attackers: 1,
                  duration: Duration(minutes: 3),
                ),
              ),
        );
  }

  List<Player> _botsScored(String week) => [
    for (final b in bots)
      b.copyWith(
        weeklyPoints: _botWeeklyPoints(b.uid),
        scoreWeek: week,
        score: _botWeeklyPoints(b.uid) * 3,
        clanId: _clanIdOf(b.uid),
        clanTag: _clan(_clanIdOf(b.uid))?.tag,
      ),
  ];

  @override
  Stream<Map<String, CellOwnership>> watchRegions(List<String> regions) {
    final wanted = regions.toSet();
    Map<String, CellOwnership> snapshot() => {
      for (final e in _cells.entries)
        if (wanted.contains(CellId.parse(e.key).region)) e.key: e.value,
    };
    late StreamController<Map<String, CellOwnership>> controller;
    StreamSubscription<void>? sub;
    controller = StreamController<Map<String, CellOwnership>>(
      onListen: () {
        controller.add(snapshot());
        sub = _changes.stream.listen((_) => controller.add(snapshot()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> claimCells(Player player, List<CellId> cells) async {
    if (cells.isEmpty) return;
    final now = clock();
    final week = isoWeekKey(now);
    var gained = 0;
    var points = 0;
    for (final c in cells) {
      final prev = _cells[c.id];
      if (prev?.ownerId == player.uid) continue;
      gained++;
      points += prev == null
          ? GameRules.cellNewPoints
          : GameRules.cellStealPoints;
      _cells[c.id] = CellOwnership(
        cellId: c.id,
        ownerId: player.uid,
        ownerName: player.name,
        color: player.color,
        capturedAt: now,
      );
    }
    // Sunucudaki Cloud Function'ın yaptığı puan hesabının yerel karşılığı.
    final me = _player;
    if (me != null) {
      final mine = _cells.values.where((o) => o.ownerId == me.uid).length;
      await _storePlayer(
        me.uid == player.uid
            ? me.copyWith(
                totalCells: mine,
                weeklyCells: me.weeklyScore(week) + gained,
                weekKey: week,
              )
            : me.copyWith(totalCells: mine),
      ); // rakip bizden hücre aldıysa
      if (me.uid == player.uid) await _addScore(points);
    }
    await _persistCells();
    _changes.add(null);
  }

  /// Demo: sunucudaki `submitRunPath`'in yerel karşılığı (rota güvenilir
  /// kabul edilir; hız denetimini istemci RunTracker zaten yaptı).
  @override
  Future<RunPathResult> submitRunPath(
    Player player,
    String runId,
    List<PathPoint> points,
  ) async {
    final ids = <CellId>[];
    final seen = <CellId>{};
    PathPoint? prev = _pathLast[runId];
    for (final p in points) {
      final cells = prev == null || p.gap
          ? [CellGrid.cellAt(p.position)]
          : CellGrid.cellsAlongSegment(prev.position, p.position);
      for (final c in cells) {
        if (seen.add(c)) ids.add(c);
      }
      prev = p;
    }
    if (prev != null) _pathLast[runId] = prev;
    var fresh = 0;
    var stolen = 0;
    for (final c in ids) {
      final owner = _cells[c.id]?.ownerId;
      if (owner == player.uid) continue;
      if (owner == null) {
        fresh++;
      } else {
        stolen++;
      }
    }
    final before = _player?.score ?? 0;
    await claimCells(player, ids);
    return RunPathResult(
      newCells: fresh,
      capturedCells: stolen,
      points: (_player?.score ?? 0) - before,
    );
  }

  final Map<String, PathPoint> _pathLast = {};

  /// Demo için: [center] çevresine rakip botların bölgelerini yerleştirir.
  /// Yalnızca bir kez çalışır.
  Future<void> seedRivalsAround(CellId center) async {
    final prefs = await _p;
    if (prefs.getBool(_kSeeded) ?? false) return;
    final now = clock();
    for (final bot in bots) {
      // Her bot için merkeze 4-10 hücre uzaklıkta rastgele yürüyüşle bir alan.
      var r = center.row + _random.nextInt(13) - 6;
      var c = center.col + _random.nextInt(13) - 6;
      for (var i = 0; i < 40; i++) {
        final id = CellId(r, c);
        if ((r - center.row).abs() + (c - center.col).abs() > 2) {
          _cells[id.id] = CellOwnership(
            cellId: id.id,
            ownerId: bot.uid,
            ownerName: bot.name,
            color: bot.color,
            capturedAt: now,
          );
        }
        switch (_random.nextInt(4)) {
          case 0:
            r++;
          case 1:
            r--;
          case 2:
            c++;
          default:
            c--;
        }
      }
    }
    await prefs.setBool(_kSeeded, true);
    await _persistCells();
    _changes.add(null);
  }

  @override
  Future<void> saveRun(String uid, RunSummary run) async {
    _runs.insert(0, run);
    final me = _player;
    if (me != null) {
      await _storePlayer(
        me.copyWith(
          totalDistanceMeters: me.totalDistanceMeters + run.distanceMeters,
        ),
      );
    }
    await (await _p).setString(
      _kRuns,
      jsonEncode([
        for (final r in _runs.take(100)) {'id': r.id, ...r.toMap()},
      ]),
    );
  }

  @override
  Future<List<RunSummary>> loadRuns(String uid, {int limit = 50}) async =>
      _runs.take(limit).toList();

  @override
  Future<List<Player>> weeklyLeaderboard(
    String weekKey, {
    int limit = 100,
  }) async {
    final players = <Player>[..._botsScored(weekKey), ?_player]
      ..removeWhere((p) => p.weeklyPointsFor(weekKey) <= 0)
      ..sort(
        (a, b) =>
            b.weeklyPointsFor(weekKey).compareTo(a.weeklyPointsFor(weekKey)),
      );
    return players.take(limit).toList();
  }

  @override
  Future<List<Player>> allTimeLeaderboard({int limit = 100}) async {
    final players = <Player>[..._botsScored(isoWeekKey(clock())), ?_player]
      ..removeWhere((p) => p.score <= 0)
      ..sort((a, b) => b.score.compareTo(a.score));
    return players.take(limit).toList();
  }

  @override
  Future<List<Clan>> clanLeaderboard(String weekKey, {int limit = 100}) async {
    final bots = _botsScored(weekKey);
    final clans = <Clan>[
      for (final e in _clans.entries)
        () {
          final c = Clan.fromMap(e.key, e.value);
          // Demo: botların puanı canlı hesaplanır, oyuncununki saklanır.
          final botPts = bots
              .where((b) => _membersOf(e.key).containsKey(b.uid))
              .fold<int>(0, (s, b) => s + b.weeklyPointsFor(weekKey));
          return Clan(
            id: c.id,
            name: c.name,
            tag: c.tag,
            flag: c.flag,
            leaderUid: c.leaderUid,
            memberCount: c.memberCount,
            inviteCode: c.inviteCode,
            weeklyScore: c.weeklyPointsFor(weekKey) + botPts,
            scoreWeek: weekKey,
          );
        }(),
    ]..removeWhere((c) => c.weeklyPointsFor(weekKey) <= 0);
    clans.sort(
      (a, b) =>
          b.weeklyPointsFor(weekKey).compareTo(a.weeklyPointsFor(weekKey)),
    );
    return clans.take(limit).toList();
  }

  @override
  Future<int?> rankOf(Player p, {String? weekKey}) async {
    final list = weekKey == null
        ? await allTimeLeaderboard(limit: 1000)
        : await weeklyLeaderboard(weekKey, limit: 1000);
    final i = list.indexWhere((x) => x.uid == p.uid);
    return i < 0 ? null : i + 1;
  }

  @override
  Future<bool> verifyProPurchase({
    required String productId,
    required String purchaseToken,
  }) async {
    // Demo modunda sunucu yok: satın alma güvenilir kabul edilir.
    final me = _player;
    if (me != null) await _storePlayer(me.copyWith(isPro: true));
    return true;
  }

  Future<void> _persistCells() async {
    await (await _p).setString(
      _kCells,
      jsonEncode({
        for (final e in _cells.entries)
          e.key: e.value.toMap(CellId.parse(e.key).region),
      }),
    );
  }

  // =====================================================================
  // v2: simge yapılar, altın, kule, kuşatma, klan, profil (demo)
  // Sunucudaki Cloud Functions'ın yerel karşılığı; kurallar GameRules ve
  // SiegeEngine'dan gelir.
  // =====================================================================

  Player _requirePlayer() {
    final me = _player;
    if (me == null) throw const GameException('Önce profil oluştur.');
    return me;
  }

  Future<void> _ensureV2() => _v2Loaded ??= _loadV2();

  Future<void> _loadV2() async {
    final prefs = await _p;
    final rawL = prefs.getString(_kLandmarks);
    if (rawL != null) {
      (jsonDecode(rawL) as Map<String, dynamic>).forEach((k, v) {
        _landmarks[k] = Landmark.fromMap(k, v as Map<String, dynamic>);
      });
    }
    final rawC = prefs.getString(_kClans);
    if (rawC != null) {
      (jsonDecode(rawC) as Map<String, dynamic>).forEach((k, v) {
        _clans[k] = Map<String, dynamic>.from(v as Map);
      });
    } else {
      _clans[demoClanId] = {
        ...demoClan.toMap(),
        'members': {'bot-1': 0, 'bot-2': 1},
      };
    }
    _blocked.addAll(prefs.getStringList(_kBlocked) ?? const []);
    _reports.addAll(prefs.getStringList(_kReports) ?? const []);
    final rawR = prefs.getString(_kRunReward);
    if (rawR != null) {
      _runReward = Map<String, dynamic>.from(jsonDecode(rawR) as Map);
    }
  }

  Future<void> _persistLandmarks() async {
    await (await _p).setString(
      _kLandmarks,
      jsonEncode({for (final e in _landmarks.entries) e.key: e.value.toMap()}),
    );
    _landmarkChanges.add(null);
  }

  Future<void> _persistClans() async {
    await (await _p).setString(_kClans, jsonEncode(_clans));
  }

  Clan? _clan(String? id) {
    final m = id == null ? null : _clans[id];
    return m == null ? null : Clan.fromMap(id!, m);
  }

  Map<String, int> _membersOf(String clanId) {
    final m = _clans[clanId]?['members'];
    return m is Map
        ? {for (final e in m.entries) e.key as String: (e.value as num).toInt()}
        : {};
  }

  String? _clanIdOf(String uid) {
    if (uid == _player?.uid) return _player?.clanId;
    for (final id in _clans.keys) {
      if (_membersOf(id).containsKey(uid)) return id;
    }
    return null;
  }

  /// Yapının üstünde gösterilecek bayrak: klan varsa klan bayrağı.
  FlagSpec _displayFlag(Player p) => _clan(p.clanId)?.flag ?? p.effectiveFlag;

  /// Oyuncu bilgisi (klan, bayrak, isim, foto) değişince sahip olduğu
  /// yapılardaki kopyaları günceller (sunucu tetikleyicisinin karşılığı).
  Future<void> _refreshMyLandmarks() async {
    final me = _player;
    if (me == null) return;
    var changed = false;
    for (final l in _landmarks.values.toList()) {
      if (l.ownerUid != me.uid) continue;
      _landmarks[l.id] = l.copyWith(
        ownerName: me.name,
        ownerPhotoUrl: me.visiblePhotoUrl,
        ownerClanId: me.clanId,
        ownerClanTag: me.clanTag,
        ownerFlag: _displayFlag(me),
      );
      changed = true;
    }
    if (changed) await _persistLandmarks();
  }

  @override
  Stream<Player?> watchPlayer(String uid) {
    late StreamController<Player?> controller;
    StreamSubscription<void>? sub;
    Player? current() => _player?.uid == uid ? _player : null;
    controller = StreamController<Player?>(
      onListen: () async {
        await _ensureV2();
        if (controller.isClosed) return;
        controller.add(current());
        sub = _playerChanges.stream.listen((_) => controller.add(current()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Stream<List<Landmark>> watchLandmarks(List<String> regions) {
    final wanted = regions.toSet();
    List<Landmark> snapshot() => [
      for (final l in _landmarks.values)
        if (wanted.contains(l.region)) l,
    ];
    late StreamController<List<Landmark>> controller;
    StreamSubscription<void>? sub;
    controller = StreamController<List<Landmark>>(
      onListen: () async {
        await _ensureV2();
        if (controller.isClosed) return;
        controller.add(snapshot());
        sub = _landmarkChanges.stream.listen((_) => controller.add(snapshot()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  /// Tüm demo yapıları (test/teşhis için).
  List<Landmark> get allLandmarks => List.unmodifiable(_landmarks.values);

  static LatLng _offset(LatLng p, double meters, double bearingDeg) {
    final b = bearingDeg * math.pi / 180;
    final dLat = meters * math.cos(b) / 111320;
    final dLng =
        meters * math.sin(b) / (111320 * math.cos(p.latitude * math.pi / 180));
    return LatLng(p.latitude + dLat, p.longitude + dLng);
  }

  /// Demo: ilk çağrıda [p] çevresine (150-900 m) 8 simge yapı yerleştirir.
  /// Bir kısmı bot klanı "RÜZ"e ait ve kuleli (1/8/20 sa önce); biri sahipsiz.
  @override
  Future<void> ensureLandmarksNear(LatLng p) async {
    await _ensureV2();
    final prefs = await _p;
    if (prefs.getBool(_kLandmarksSeeded) ?? false) return;
    final now = clock();
    const ruz = demoClan;
    final b1 = bots[0], b2 = bots[1], b3 = bots[2];

    Landmark make(
      String id,
      String name,
      LandmarkTier tier,
      double meters,
      double bearing, {
      Player? owner,
      bool clan = false,
      Duration? towerAge,
      Duration ownedFor = const Duration(hours: 2),
    }) {
      final pos = _offset(p, meters, bearing);
      final since = now.subtract(
        towerAge != null && towerAge > ownedFor ? towerAge : ownedFor,
      );
      return Landmark(
        id: id,
        name: name,
        position: pos,
        tier: tier,
        radiusMeters: GameRules.radiusMeters(tier),
        region: CellGrid.cellAt(pos).region,
        source: 'demo',
        ownerUid: owner?.uid,
        ownerName: owner?.name,
        ownerClanId: clan ? ruz.id : null,
        ownerClanTag: clan ? ruz.tag : null,
        ownerFlag: owner == null
            ? null
            : (clan ? ruz.flag : owner.effectiveFlag),
        capturedAt: owner == null ? null : since,
        incomeSince: owner == null ? null : since,
        tower: owner == null || towerAge == null
            ? null
            : Tower(
                builderUid: owner.uid,
                builtAt: now.subtract(towerAge),
                cost: GameRules.towerCost(tier),
              ),
      );
    }

    final list = [
      make('demo_saat_kulesi', 'Eski Saat Kulesi', LandmarkTier.local, 180, 20),
      make(
        'demo_tas_cesme',
        'Taş Çeşme',
        LandmarkTier.local,
        300,
        110,
        owner: b1,
        clan: true,
        towerAge: const Duration(hours: 1),
      ),
      make(
        'demo_seyir_terasi',
        'Seyir Terası',
        LandmarkTier.local,
        420,
        200,
        owner: b3,
      ),
      make(
        'demo_kale_burcu',
        'Kale Burcu',
        LandmarkTier.local,
        520,
        290,
        owner: b2,
        clan: true,
      ),
      make(
        'demo_liman_feneri',
        'Liman Feneri',
        LandmarkTier.local,
        880,
        160,
        owner: b3,
        ownedFor: const Duration(hours: 5),
      ),
      make(
        'demo_tarihi_han',
        'Tarihi Kervan Hanı',
        LandmarkTier.historic,
        600,
        60,
        owner: b3,
      ),
      make(
        'demo_eski_sur',
        'Eski Sur Kapısı',
        LandmarkTier.historic,
        700,
        330,
        owner: b2,
        clan: true,
        towerAge: const Duration(hours: 8),
      ),
      make(
        'demo_antik_tiyatro',
        'Demo Antik Tiyatro',
        LandmarkTier.legendary,
        850,
        250,
        owner: b1,
        clan: true,
        towerAge: const Duration(hours: 20),
      ),
    ];
    for (final l in list) {
      _landmarks.putIfAbsent(l.id, () => l);
    }
    await prefs.setBool(_kLandmarksSeeded, true);
    await _persistLandmarks();
  }

  @override
  Future<SiegeStatus> siegePing(
    String landmarkId,
    LatLng position, {
    required double accuracyMeters,
  }) async {
    await _ensureV2();
    final me = _requirePlayer();
    final l = _landmarks[landmarkId];
    if (l == null) throw const GameException('Simge yapı bulunamadı.');
    final now = clock();
    final until = _vehicleCooldownUntil;
    if (until != null && now.isBefore(until)) {
      return const SiegeStatus(state: SiegeState.vehicleCooldown);
    }
    final req = GameRules.captureRequirement(l, now);
    final out = _siege.ping(
      l,
      SiegePing(
        uid: me.uid,
        position: position,
        accuracyMeters: accuracyMeters,
        time: now,
        clanId: me.clanId,
        clanTag: me.clanTag,
        name: me.name,
        photoUrl: me.visiblePhotoUrl,
        flag: _displayFlag(me),
      ),
      lastPosition: _lastPos,
      lastPositionAt: _lastPosAt,
      clanOf: _clanIdOf,
    );
    if (out.updateLastPosition) {
      _lastPos = position;
      _lastPosAt = now;
    }
    if (out.changed) {
      _landmarks[l.id] = out.landmark;
      await _persistLandmarks();
    }
    final current = _player;
    if (current != null &&
        out.refundUid == current.uid &&
        out.refundAmount > 0) {
      await _storePlayer(
        current.copyWith(coins: current.coins + out.refundAmount),
      );
    }
    if (out.status.state == SiegeState.tooFast) {
      _vehicleCooldownUntil = now.add(GameRules.vehicleCooldown);
    }
    if (out.captured) await _addScore(GameRules.capturePoints(l.tier, req));
    return out.status;
  }

  @override
  Future<int> buildTower(String landmarkId) async {
    await _ensureV2();
    final me = _requirePlayer();
    final l = _landmarks[landmarkId];
    if (l == null) throw const GameException('Simge yapı bulunamadı.');
    if (l.ownerUid != me.uid) {
      throw const GameException(
        'Yalnızca sahip olduğun yapıya kule kurabilirsin.',
      );
    }
    if (l.tower != null) {
      throw const GameException('Bu yapıda zaten bir kule var.');
    }
    final standing = _landmarks.values
        .where((x) => x.tower?.builderUid == me.uid)
        .length;
    final limit = GameRules.towerLimit(isPro: me.isPro);
    if (standing >= limit) {
      throw GameException('Kule limitine ulaştın ($limit).');
    }
    final cost = GameRules.towerCost(l.tier);
    if (me.coins < cost) {
      throw GameException('Yetersiz altın: $cost altın gerekli.');
    }
    _landmarks[l.id] = l.copyWith(
      tower: Tower(builderUid: me.uid, builtAt: clock(), cost: cost),
    );
    await _persistLandmarks();
    final coins = me.coins - cost;
    await _storePlayer(me.copyWith(coins: coins));
    return coins;
  }

  @override
  Future<({int collected, int coins})> collectIncome() async {
    await _ensureV2();
    final me = _requirePlayer();
    final now = clock();
    var total = 0;
    var hold = 0;
    var changed = false;
    for (final l in _landmarks.values.toList()) {
      if (l.ownerUid != me.uid) continue;
      total += l.pendingIncome(now);
      if (l.incomeSince != null) {
        hold += GameRules.holdPoints(l.tier, now.difference(l.incomeSince!));
      }
      _landmarks[l.id] = l.copyWith(incomeSince: now);
      changed = true;
    }
    final collected = GameRules.applyPro(total, isPro: me.isPro);
    if (changed) await _persistLandmarks();
    final coins = me.coins + collected;
    if (collected > 0) await _storePlayer(me.copyWith(coins: coins));
    await _addScore(hold);
    return (collected: collected, coins: coins);
  }

  static String _utcDay(DateTime t) {
    final u = t.toUtc();
    return '${u.year}-${u.month.toString().padLeft(2, '0')}-'
        '${u.day.toString().padLeft(2, '0')}';
  }

  @override
  Future<({int reward, int coins})> claimRunReward(String runId) async {
    await _ensureV2();
    final me = _requirePlayer();
    final run = _runs.where((r) => r.id == runId).firstOrNull;
    if (run == null) throw const GameException('Koşu bulunamadı.');
    final claimed = List<String>.from(_runReward['claimed'] as List? ?? []);
    if (claimed.contains(runId)) {
      throw const GameException('Bu koşunun ödülü zaten alındı.');
    }
    final day = _utcDay(clock());
    final today = _runReward['day'] == day
        ? (_runReward['today'] as num? ?? 0).toInt()
        : 0;
    final secs = run.duration.inMilliseconds / 1000;
    final kmh = secs <= 0 ? double.infinity : run.distanceMeters / secs * 3.6;
    final reward = kmh > GameRules.maxSpeedKmh
        ? 0
        : GameRules.runReward(run.distanceMeters, alreadyToday: today);
    claimed.add(runId);
    _runReward = {
      'day': day,
      'today': today + reward,
      'claimed': claimed.length > 200
          ? claimed.sublist(claimed.length - 200)
          : claimed,
    };
    await (await _p).setString(_kRunReward, jsonEncode(_runReward));
    final coins = me.coins + reward;
    if (reward > 0) await _storePlayer(me.copyWith(coins: coins));
    await _addScore(GameRules.runPoints(run.distanceMeters, kmh));
    return (reward: reward, coins: coins);
  }

  static final _tagPattern = RegExp(r'^[A-Z0-9ÇĞİÖŞÜ]{2,4}$');
  static const _codeChars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  @override
  Future<String> createClan({
    required String name,
    required String tag,
    required FlagSpec flag,
  }) async {
    await _ensureV2();
    final me = _requirePlayer();
    if (!me.isPro) throw const GameException('Klan kurmak için Pro gerekli.');
    if (me.clanId != null) {
      throw const GameException('Zaten bir klandasın. Önce ayrılmalısın.');
    }
    final n = name.trim();
    if (n.length < 3 || n.length > 24) {
      throw const GameException('Klan adı 3-24 karakter olmalı.');
    }
    final t = tag.trim().toUpperCase();
    if (!_tagPattern.hasMatch(t)) {
      throw const GameException('Etiket 2-4 büyük harf veya rakam olmalı.');
    }
    if (_clans.values.any((c) => c['tag'] == t)) {
      throw const GameException('Bu etiket başka bir klanda kullanılıyor.');
    }
    String code;
    do {
      code = String.fromCharCodes([
        for (var i = 0; i < 6; i++)
          _codeChars.codeUnitAt(_random.nextInt(_codeChars.length)),
      ]);
    } while (_clans.values.any((c) => c['inviteCode'] == code));
    final now = clock().millisecondsSinceEpoch;
    final id = 'clan-$now';
    _clans[id] = {
      ...Clan(
        id: id,
        name: n,
        tag: t,
        flag: flag,
        leaderUid: me.uid,
        memberCount: 1,
        inviteCode: code,
      ).toMap(),
      'createdAt': now,
      'members': {me.uid: now},
    };
    await _persistClans();
    await _storePlayer(me.copyWith(clanId: id, clanTag: t));
    await _refreshMyLandmarks();
    return id;
  }

  @override
  Future<String> joinClan(String inviteCode) async {
    await _ensureV2();
    final me = _requirePlayer();
    final code = inviteCode.trim().toUpperCase();
    final entry = _clans.entries
        .where((e) => e.value['inviteCode'] == code)
        .firstOrNull;
    if (entry == null) throw const GameException('Davet kodu geçersiz.');
    if (me.clanId == entry.key) return entry.key;
    if (me.clanId != null) {
      throw const GameException('Zaten bir klandasın. Önce ayrılmalısın.');
    }
    final members = _membersOf(entry.key);
    if (members.length >= GameRules.maxClanMembers) {
      throw const GameException('Klan dolu (en fazla 30 üye).');
    }
    members[me.uid] = clock().millisecondsSinceEpoch;
    entry.value['members'] = members;
    entry.value['memberCount'] = members.length;
    await _persistClans();
    await _storePlayer(
      me.copyWith(clanId: entry.key, clanTag: entry.value['tag'] as String),
    );
    await _refreshMyLandmarks();
    return entry.key;
  }

  @override
  Future<void> leaveClan() async {
    await _ensureV2();
    final me = _requirePlayer();
    final id = me.clanId;
    if (id == null) return;
    final clan = _clans[id];
    if (clan != null) {
      final members = _membersOf(id)..remove(me.uid);
      if (members.isEmpty) {
        _clans.remove(id);
      } else {
        clan['members'] = members;
        clan['memberCount'] = members.length;
        if (clan['leaderUid'] == me.uid) {
          // En eski üye lider olur.
          final oldest = members.entries.reduce(
            (a, b) => a.value <= b.value ? a : b,
          );
          clan['leaderUid'] = oldest.key;
        }
      }
      await _persistClans();
    }
    await _storePlayer(me.copyWith(clanId: null, clanTag: null));
    await _refreshMyLandmarks();
  }

  @override
  Future<Clan?> loadClan(String clanId) async {
    await _ensureV2();
    return _clan(clanId);
  }

  @override
  Future<List<Player>> clanMembers(String clanId) async {
    await _ensureV2();
    final clan = _clan(clanId);
    if (clan == null) return const [];
    final members = _membersOf(clanId).entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final me = _player;
    return [
      for (final e in members)
        if (me != null && e.key == me.uid)
          me
        else
          for (final b in bots)
            if (b.uid == e.key) b.copyWith(clanId: clanId, clanTag: clan.tag),
    ];
  }

  @override
  Future<void> saveFlag(String uid, FlagSpec flag) async {
    await _ensureV2();
    final me = _requirePlayer();
    await _storePlayer(me.copyWith(flag: flag));
    await _refreshMyLandmarks();
  }

  /// Demo: fotoğraf `data:image/jpeg;base64,...` URL'i olarak saklanır.
  @override
  Future<String> uploadPhoto(String uid, Uint8List jpeg) async {
    await _ensureV2();
    final me = _requirePlayer();
    final url = 'data:image/jpeg;base64,${base64Encode(jpeg)}';
    await _storePlayer(me.copyWith(photoUrl: url));
    await _refreshMyLandmarks();
    return url;
  }

  @override
  Future<void> reportUser(String targetUid, String reason) async {
    await _ensureV2();
    if (_reports.contains(targetUid)) return;
    _reports.add(targetUid);
    await (await _p).setStringList(_kReports, _reports);
  }

  @override
  Future<void> setBlocked(
    String uid,
    String otherUid, {
    required bool blocked,
  }) async {
    await _ensureV2();
    if (blocked) {
      _blocked.add(otherUid);
    } else {
      _blocked.remove(otherUid);
    }
    await (await _p).setStringList(_kBlocked, _blocked.toList());
  }

  @override
  Future<Set<String>> blockedUsers(String uid) async {
    await _ensureV2();
    return Set.of(_blocked);
  }

  @override
  Future<void> saveFcmToken(String uid, String token) async {
    await (await _p).setString(_kFcmToken, token);
  }
}
