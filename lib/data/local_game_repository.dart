import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../core/geo/cell_grid.dart';
import '../core/models/models.dart';
import 'game_repository.dart';

/// Firebase kurulmadan çalışan demo modu. Veriler cihazda saklanır ve
/// oyunu test edebilmek için ilk konumun çevresine rakip botlar yerleştirilir.
class LocalGameRepository implements GameRepository {
  LocalGameRepository({SharedPreferences? prefs, math.Random? random})
    : _prefsOverride = prefs,
      _random = random ?? math.Random();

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

  final SharedPreferences? _prefsOverride;
  final math.Random _random;
  SharedPreferences? _prefs;

  final Map<String, CellOwnership> _cells = {};
  final _changes = StreamController<void>.broadcast();
  Player? _player;
  final List<RunSummary> _runs = [];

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
    return _uid;
  }

  @override
  Future<Player?> loadPlayer(String uid) async => _player;

  @override
  Future<void> savePlayer(Player player) async {
    _player = player;
    await (await _p).setString(_kPlayer, jsonEncode(player.toMap()));
  }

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
    final now = DateTime.now();
    final week = isoWeekKey(now);
    var gained = 0;
    for (final c in cells) {
      final prev = _cells[c.id];
      if (prev?.ownerId == player.uid) continue;
      gained++;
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
      await savePlayer(
        me.uid == player.uid
            ? me.copyWith(
                totalCells: mine,
                weeklyCells: me.weeklyScore(week) + gained,
                weekKey: week,
              )
            : me.copyWith(totalCells: mine),
      ); // rakip bizden hücre aldıysa
    }
    await _persistCells();
    _changes.add(null);
  }

  /// Demo için: [center] çevresine rakip botların bölgelerini yerleştirir.
  /// Yalnızca bir kez çalışır.
  Future<void> seedRivalsAround(CellId center) async {
    final prefs = await _p;
    if (prefs.getBool(_kSeeded) ?? false) return;
    final now = DateTime.now();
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
      await savePlayer(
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
    final counts = <String, int>{};
    for (final o in _cells.values) {
      counts[o.ownerId] = (counts[o.ownerId] ?? 0) + 1;
    }
    final players = <Player>[
      for (final b in bots)
        b.copyWith(
          totalCells: counts[b.uid] ?? 0,
          weeklyCells: counts[b.uid] ?? 0,
          weekKey: weekKey,
        ),
      ?_player,
    ]..sort((a, b) => b.weeklyScore(weekKey).compareTo(a.weeklyScore(weekKey)));
    return players.take(limit).toList();
  }

  @override
  Future<bool> verifyProPurchase({
    required String productId,
    required String purchaseToken,
  }) async {
    // Demo modunda sunucu yok: satın alma güvenilir kabul edilir.
    final me = _player;
    if (me != null) await savePlayer(me.copyWith(isPro: true));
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
}
