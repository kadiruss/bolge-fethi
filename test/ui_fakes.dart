import 'dart:async';

import 'package:bolge_fethi/core/economy/rules.dart';
import 'package:bolge_fethi/core/geo/cell_grid.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/data/local_game_repository.dart';
import 'package:bolge_fethi/services/location_service.dart';
import 'package:bolge_fethi/services/subscription_service.dart';
import 'package:bolge_fethi/state/game_controller.dart';
import 'package:bolge_fethi/state/world_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'game_flow_test.dart' show FakeLocation;

const testCenter = LatLng(41.0256, 28.9744);

/// Bellek içi WorldController: her public üyeyi ezer, çağrıları kaydeder.
class FakeWorldController extends WorldController {
  FakeWorldController({Player? me})
    : super(repo: LocalGameRepository(), location: LocationService()) {
    this.me =
        me ?? const Player(uid: 'me', name: 'Test Fatih', color: 0xFF1E88E5);
  }

  final calls = <String>[];
  final _msgs = StreamController<String>.broadcast();
  Set<String> visibleRegions = {};
  Uint8List? uploaded;
  FlagSpec? savedFlag;
  String validInviteCode = 'ABC123';
  int nextRunReward = 0;

  void emit(String msg) => _msgs.add(msg);

  void setLandmarks(List<Landmark> l) {
    landmarks = l;
    notifyListeners();
  }

  void replace(Landmark l) {
    landmarks = [for (final x in landmarks) x.id == l.id ? l : x];
  }

  @override
  Stream<String> get messages => _msgs.stream;

  @override
  List<Landmark> get myLandmarks => landmarks
      .where((l) => l.ownerUid != null && l.ownerUid == me?.uid)
      .toList();

  @override
  int pendingIncome(DateTime now) => GameRules.applyPro(
    myLandmarks.fold(0, (s, l) => s + l.pendingIncome(now)),
    isPro: me?.isPro ?? false,
  );

  @override
  int get myTowerCount =>
      myLandmarks.where((l) => l.tower?.builderUid == me?.uid).length;

  @override
  int get towerLimit => GameRules.towerLimit(isPro: me?.isPro ?? false);

  @override
  bool isInRange(Landmark l) =>
      position != null &&
      CellGrid.haversineMeters(position!, l.position) <= l.radiusMeters;

  @override
  bool isFriendly(Landmark l) =>
      l.ownerUid != null &&
      (l.ownerUid == me?.uid ||
          (l.ownerClanId != null && l.ownerClanId == me?.clanId));

  @override
  String? cannotBuildTowerReason(Landmark l) {
    if (l.ownerUid != me?.uid) return 'Bu yapı senin değil.';
    if (l.tower != null) return 'Bu yapıda zaten kule var.';
    if (myTowerCount >= towerLimit) {
      return 'Kule limitine ulaştın ($towerLimit).';
    }
    final cost = GameRules.towerCost(l.tier);
    if ((me?.coins ?? 0) < cost) return 'Yetersiz altın: $cost 🪙 gerekli.';
    return null;
  }

  @override
  String? photoFor(String? uid, String? url) =>
      uid != null && blocked.contains(uid) ? null : url;

  @override
  Future<void> init(String uid) async => calls.add('init:$uid');

  @override
  void setVisibleRegions(Set<String> regions) {
    calls.add('regions');
    visibleRegions = regions;
  }

  @override
  void updatePosition(LatLng p) {
    position = p;
    notifyListeners();
  }

  @override
  Future<void> startSiege(String landmarkId) async {
    calls.add('startSiege:$landmarkId');
    siegeLandmarkId = landmarkId;
    siegeStatus = const SiegeStatus(state: SiegeState.capturing);
    notifyListeners();
  }

  @override
  Future<void> stopSiege() async {
    calls.add('stopSiege');
    siegeLandmarkId = null;
    siegeStatus = null;
    notifyListeners();
  }

  void setSiege(String? id, SiegeStatus? status) {
    siegeLandmarkId = id;
    siegeStatus = status;
    notifyListeners();
  }

  @override
  Future<void> buildTower(String landmarkId) async {
    calls.add('buildTower:$landmarkId');
    final l = landmarks.firstWhere((x) => x.id == landmarkId);
    final cost = GameRules.towerCost(l.tier);
    replace(
      _copy(
        l,
        tower: Tower(builderUid: me!.uid, builtAt: DateTime.now(), cost: cost),
      ),
    );
    me = me!.copyWith(coins: me!.coins - cost);
    notifyListeners();
  }

  @override
  Future<int> collectIncome() async {
    calls.add('collectIncome');
    final now = DateTime.now();
    final got = pendingIncome(now);
    for (final l in myLandmarks) {
      replace(_copy(l, incomeSince: now));
    }
    me = me!.copyWith(coins: me!.coins + got);
    notifyListeners();
    return got;
  }

  @override
  Future<int> claimRunReward(String runId) async {
    calls.add('claimRunReward:$runId');
    return nextRunReward;
  }

  @override
  Future<void> createClan({
    required String name,
    required String tag,
    required FlagSpec flag,
  }) async {
    calls.add('createClan:$name:$tag');
    clan = Clan(
      id: 'clan1',
      name: name,
      tag: tag,
      flag: flag,
      leaderUid: me!.uid,
      memberCount: 1,
      inviteCode: 'NEW001',
    );
    me = me!.copyWith(clanId: 'clan1', clanTag: tag);
    clanMembers = [me!];
    notifyListeners();
  }

  @override
  Future<void> joinClan(String inviteCode) async {
    calls.add('joinClan:$inviteCode');
    if (inviteCode != validInviteCode) {
      throw Exception('Davet kodu geçersiz.');
    }
    const leader = Player(uid: 'lead', name: 'Kaptan', color: 0xFFE53935);
    clan = const Clan(
      id: 'clan2',
      name: 'Boğaz Kartalları',
      tag: 'BGZ',
      flag: FlagSpec(pattern: 'horizontal', emblem: 'star'),
      leaderUid: 'lead',
      memberCount: 2,
      inviteCode: 'ABC123',
    );
    me = me!.copyWith(clanId: 'clan2', clanTag: 'BGZ');
    clanMembers = [leader, me!];
    notifyListeners();
  }

  @override
  Future<void> leaveClan() async {
    calls.add('leaveClan');
    clan = null;
    clanMembers = const [];
    me = me!.copyWith(clanId: null, clanTag: null);
    notifyListeners();
  }

  @override
  Future<void> saveFlag(FlagSpec flag) async {
    calls.add('saveFlag');
    savedFlag = flag;
    me = me!.copyWith(flag: flag);
    notifyListeners();
  }

  @override
  Future<void> uploadPhoto(Uint8List imageBytes) async {
    calls.add('uploadPhoto');
    uploaded = imageBytes;
    notifyListeners();
  }

  @override
  Future<void> reportUser(String uid, String reason) async =>
      calls.add('report:$uid:$reason');

  @override
  Future<void> setBlocked(String uid, {required bool blocked}) async {
    calls.add('block:$uid:$blocked');
    this.blocked = blocked
        ? {...this.blocked, uid}
        : ({...this.blocked}..remove(uid));
    notifyListeners();
  }

  @override
  void dispose() {
    _msgs.close();
    super.dispose();
  }
}

Landmark _copy(Landmark l, {Tower? tower, DateTime? incomeSince}) => Landmark(
  id: l.id,
  name: l.name,
  position: l.position,
  tier: l.tier,
  radiusMeters: l.radiusMeters,
  region: l.region,
  source: l.source,
  ownerUid: l.ownerUid,
  ownerName: l.ownerName,
  ownerPhotoUrl: l.ownerPhotoUrl,
  ownerClanId: l.ownerClanId,
  ownerClanTag: l.ownerClanTag,
  ownerFlag: l.ownerFlag,
  capturedAt: l.capturedAt,
  incomeSince: incomeSince ?? l.incomeSince,
  protectedUntil: l.protectedUntil,
  tower: tower ?? l.tower,
  siege: l.siege,
);

/// [testCenter]'dan [northMeters] kuzeyde test yapısı.
Landmark testLandmark({
  String id = 'osm_node_1',
  String name = 'Galata Kulesi',
  LandmarkTier tier = LandmarkTier.historic,
  double northMeters = 0,
  String? ownerUid,
  String? ownerName,
  String? ownerClanId,
  String? ownerClanTag,
  FlagSpec? ownerFlag,
  DateTime? incomeSince,
  DateTime? protectedUntil,
  Tower? tower,
  Siege? siege,
}) => Landmark(
  id: id,
  name: name,
  position: LatLng(
    testCenter.latitude + northMeters / 111320,
    testCenter.longitude,
  ),
  tier: tier,
  radiusMeters: GameRules.radiusMeters(tier),
  region: CellGrid.cellAt(testCenter).region,
  ownerUid: ownerUid,
  ownerName: ownerName,
  ownerClanId: ownerClanId,
  ownerClanTag: ownerClanTag,
  ownerFlag: ownerFlag,
  incomeSince: incomeSince,
  protectedUntil: protectedUntil,
  tower: tower,
  siege: siege,
);

/// GameController (isPro için) + FakeWorldController sağlayıcıları.
GameController testGame({bool isPro = false}) {
  final game = GameController(
    repo: LocalGameRepository(),
    location: FakeLocation(testCenter),
  );
  game.uid = 'me';
  game.loading = false;
  game.player = Player(
    uid: 'me',
    name: 'Test Fatih',
    color: 0xFF1E88E5,
    isPro: isPro,
  );
  return game;
}

Future<void> pumpHost(
  WidgetTester tester, {
  required FakeWorldController world,
  GameController? game,
  required Widget child,
  bool scaffold = true,
}) async {
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<GameController>.value(value: game ?? testGame()),
        ChangeNotifierProvider<WorldController>.value(value: world),
        // Tembel: yalnızca Pro ekranı açılınca oluşur (Play Billing kanalı yok).
        Provider<SubscriptionService>(
          create: (_) => SubscriptionService(verify: (_, _) async => false),
        ),
      ],
      child: MaterialApp(home: scaffold ? Scaffold(body: child) : child),
    ),
  );
  await tester.pump();
}

/// Ağacı söker; bekleyen zamanlayıcı/animasyon kalmaz.
Future<void> teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}
