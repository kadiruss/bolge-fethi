import 'dart:convert';
import 'dart:typed_data';

import 'package:bolge_fethi/core/geo/cell_grid.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/data/local_game_repository.dart';
import 'package:bolge_fethi/state/world_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'game_flow_test.dart' show FakeLocation;

void main() {
  const start = LatLng(40.9900, 29.0270);

  late DateTime now;
  DateTime clock() => now;

  late SharedPreferences prefs;
  late List<String> messages;

  setUp(() async {
    now = DateTime(2026, 11, 28, 10);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    messages = [];
  });

  Future<(LocalGameRepository, WorldController)> boot({
    bool createProfile = true,
  }) async {
    final repo = LocalGameRepository(prefs: prefs, clock: clock);
    final uid = await repo.signIn();
    if (createProfile && await repo.loadPlayer(uid) == null) {
      await repo.savePlayer(
        Player(uid: uid, name: 'Test Fatih', color: 0xFF1E88E5),
      );
    }
    final world = WorldController(
      repo: repo,
      location: FakeLocation(start),
      clock: clock,
    );
    world.messages.listen(messages.add);
    await world.init(uid);
    return (repo, world);
  }

  /// Mesaj akışı asenkron: önce olay kuyruğunu boşalt.
  Future<String> lastMessage() async {
    await pumpEventQueue();
    return messages.last;
  }

  Landmark lm(LocalGameRepository repo, String id) =>
      repo.allLandmarks.firstWhere((l) => l.id == id);

  /// Yapının konumuna "yürür" (10 dk sonra) ve kuşatıp ele geçirir.
  Future<void> capture(
    LocalGameRepository repo,
    WorldController world,
    String id,
  ) async {
    now = now.add(const Duration(minutes: 10));
    world.simulatePositionAt(lm(repo, id).position);
    await world.startSiege(id);
    for (var i = 0; i < 12 && world.isSieging; i++) {
      now = now.add(const Duration(seconds: 30));
      await world.pingNow();
    }
    await pumpEventQueue();
    expect(world.isSieging, isFalse);
    expect(lm(repo, id).ownerUid, world.uid, reason: '$id ele geçirilmeli');
  }

  test('demo dünya: yapılar, kuşatma, gelir, kule, klan, kalıcılık', () async {
    final (repo, world) = await boot();
    expect(world.me?.name, 'Test Fatih');
    expect(world.me?.coins, 0);

    // --- Yakındaki yapılar üretilir ---
    world.simulatePositionAt(start);
    await world.ensureLandmarksNear(start); // bekleyen içe aktarmayı bekler
    await pumpEventQueue();
    expect(repo.allLandmarks, hasLength(8));
    expect(world.landmarks, hasLength(8));
    final tiers = repo.allLandmarks.map((l) => l.tier).toList();
    expect(tiers.where((t) => t == LandmarkTier.legendary), hasLength(1));
    expect(tiers.where((t) => t == LandmarkTier.historic), hasLength(2));
    expect(tiers.where((t) => t == LandmarkTier.local), hasLength(5));
    for (final l in repo.allLandmarks) {
      final d = CellGrid.haversineMeters(start, l.position);
      expect(d, inInclusiveRange(150, 900), reason: l.name);
      expect(l.region, CellGrid.cellAt(l.position).region);
    }
    expect(repo.allLandmarks.where((l) => l.ownerUid == null), hasLength(1));
    final theatre = lm(repo, 'demo_antik_tiyatro');
    expect(theatre.ownerClanTag, 'RÜZ');
    expect(theatre.tower!.level(now), 21);
    // İkinci çağrı yeniden üretmez.
    await world.ensureLandmarksNear(start, force: true);
    expect(repo.allLandmarks, hasLength(8));

    // --- Sahipsiz yapı simüle konumla 2 dk'da ele geçirilir ---
    const clockTowerId = 'demo_saat_kulesi';
    final clockTower = lm(repo, clockTowerId);
    now = now.add(const Duration(minutes: 5));
    world.simulatePositionAt(clockTower.position);
    expect(world.isInRange(world.landmarkById(clockTowerId)!), isTrue);
    await world.startSiege(clockTowerId);
    expect(world.siegeLandmarkId, clockTowerId);
    expect(world.siegeStatus?.state, SiegeState.capturing);
    expect(world.siegeStatus?.requiredSec, 120);
    for (var i = 1; i <= 3; i++) {
      now = now.add(const Duration(seconds: 30));
      await world.pingNow();
      expect(world.siegeStatus?.progressSec, 30 * i);
    }
    now = now.add(const Duration(seconds: 30));
    final seen = <SiegeState?>[];
    void track() => seen.add(world.siegeStatus?.state);
    world.addListener(track);
    await world.pingNow();
    await pumpEventQueue();
    world.removeListener(track);
    // Arayüz kutlaması için "captured" durumu temizlenmeden önce yayınlanmalı.
    expect(seen, contains(SiegeState.captured));
    expect(world.isSieging, isFalse);
    expect(world.siegeStatus, isNull);
    await pumpEventQueue();
    expect(lm(repo, clockTowerId).ownerUid, world.uid);
    expect(world.myLandmarks.map((l) => l.id), [clockTowerId]);
    expect(world.isFriendly(world.landmarkById(clockTowerId)!), isTrue);

    // --- Gelir: 3 saat sonra 3 × 5 = 15 altın ---
    now = now.add(const Duration(hours: 3));
    expect(world.pendingIncome(now), 15);
    expect(await world.collectIncome(), 15);
    expect(world.me!.coins, 15);
    expect(world.pendingIncome(now), 0);

    // --- Kule: yetersiz altın ---
    expect(
      world.cannotBuildTowerReason(world.landmarkById(clockTowerId)!),
      contains('Yetersiz altın'),
    );
    await world.buildTower(clockTowerId);
    expect(world.me!.coins, 15);
    expect(lm(repo, clockTowerId).tower, isNull);

    // --- Koşu ödülü: günlük 100 sınırı, tekrar alınamaz ---
    RunSummary runOf(String id, double meters) => RunSummary(
      id: id,
      startedAt: now,
      duration: const Duration(hours: 1),
      distanceMeters: meters,
      newCells: 0,
      capturedCells: 0,
      path: const [],
    );
    await repo.saveRun(world.uid!, runOf('r1', 7000));
    await repo.saveRun(world.uid!, runOf('r2', 5000));
    expect(await world.claimRunReward('r1'), 70);
    expect(await world.claimRunReward('r2'), 30); // 100 sınırı
    expect(await world.claimRunReward('r2'), 0);
    expect((await lastMessage()), contains('zaten'));
    expect(world.me!.coins, 115);

    // --- Kule kurulur, altın düşer ---
    expect(
      world.cannotBuildTowerReason(world.landmarkById(clockTowerId)!),
      isNull,
    );
    await world.buildTower(clockTowerId);
    await pumpEventQueue();
    expect(world.me!.coins, 65);
    expect(lm(repo, clockTowerId).tower?.builderUid, world.uid);
    expect(world.myTowerCount, 1);
    await world.buildTower(clockTowerId);
    expect((await lastMessage()), contains('zaten bir kule'));
    expect(world.me!.coins, 65);

    // --- Kule limiti (ücretsiz 3) ---
    await capture(repo, world, 'demo_seyir_terasi');
    await capture(repo, world, 'demo_liman_feneri');
    await capture(repo, world, 'demo_kale_burcu');
    expect(world.myLandmarks, hasLength(4));
    now = now.add(const Duration(hours: 30)); // 24 sa sınırı: 4 × 120
    expect(await world.collectIncome(), 480);
    expect(world.me!.coins, 545);
    await world.buildTower('demo_seyir_terasi');
    await world.buildTower('demo_liman_feneri');
    await pumpEventQueue();
    expect(world.myTowerCount, 3);
    expect(world.towerLimit, 3);
    expect(world.me!.coins, 445);
    final reason = world.cannotBuildTowerReason(
      world.landmarkById('demo_kale_burcu')!,
    );
    expect(reason, contains('Kule limitine'));
    await world.buildTower('demo_kale_burcu');
    expect(world.me!.coins, 445);
    expect(lm(repo, 'demo_kale_burcu').tower, isNull);

    // --- Bot klanına DEMO01 ile katıl ---
    await world.joinClan('demo01');
    await pumpEventQueue();
    expect(world.me!.clanTag, 'RÜZ');
    expect(world.me!.clanId, LocalGameRepository.demoClanId);
    expect(world.clan?.name, 'Rüzgar Takımı');
    expect(world.clanMembers.map((p) => p.uid), contains(world.uid));
    expect(world.clanMembers, hasLength(3));
    expect(world.isFriendly(world.landmarkById('demo_tas_cesme')!), isTrue);
    // Sahip olduğum yapılar klan etiketini/bayrağını taşır.
    expect(lm(repo, clockTowerId).ownerClanTag, 'RÜZ');
    expect(lm(repo, clockTowerId).ownerFlag, LocalGameRepository.demoClan.flag);
    // Klanın yapısı kuşatılamaz.
    now = now.add(const Duration(minutes: 10));
    world.simulatePositionAt(lm(repo, 'demo_tas_cesme').position);
    await world.startSiege('demo_tas_cesme');
    expect(world.siegeStatus?.state, SiegeState.ownLandmark);
    await world.stopSiege();

    // --- Engelleme ---
    await world.setBlocked('bot-1', blocked: true);
    expect(world.photoFor('bot-1', 'https://x/a.jpg'), isNull);
    expect(world.photoFor('bot-2', 'https://x/b.jpg'), 'https://x/b.jpg');
    expect(world.photoFor('bot-2', null), isNull);

    final coins = world.me!.coins;
    world.dispose();

    // --- Yeniden açılış: her şey korunur ---
    messages.clear();
    final (repo2, world2) = await boot();
    expect(world2.me!.coins, coins);
    expect(world2.me!.clanTag, 'RÜZ');
    expect(world2.blocked, contains('bot-1'));
    world2.updatePosition(start);
    await world2.ensureLandmarksNear(start);
    await pumpEventQueue();
    expect(repo2.allLandmarks, hasLength(8));
    expect(world2.myLandmarks, hasLength(4));
    expect(world2.myTowerCount, 3);
    expect(world2.clan?.inviteCode, 'DEMO01');
    // Koşu ödülü tekrar alınamaz.
    expect(await world2.claimRunReward('r1'), 0);

    // Klandan ayrıl
    await world2.leaveClan();
    await pumpEventQueue();
    expect(world2.me!.clanId, isNull);
    expect(world2.clan, isNull);
    expect(lm(repo2, clockTowerId).ownerClanTag, isNull);
    world2.dispose();
  });

  test('klan kurmak Pro gerektirir; bayrak ve fotoğraf', () async {
    final (repo, world) = await boot();
    const flag = FlagSpec(pattern: 'cross', emblem: 'lion');
    await world.createClan(name: 'Kuzey Kurtları', tag: 'kzy', flag: flag);
    expect(world.me!.clanId, isNull);
    expect((await lastMessage()), contains('Pro'));

    // Pro bayrak deseni Pro olmadan kaydedilmez.
    await world.saveFlag(flag);
    expect(world.me!.flag, isNull);
    await world.saveFlag(const FlagSpec(pattern: 'vertical', emblem: 'star'));
    expect(world.me!.flag?.pattern, 'vertical');

    await repo.verifyProPurchase(productId: 'demo', purchaseToken: 'demo');
    await pumpEventQueue();
    expect(world.me!.isPro, isTrue);
    expect(world.towerLimit, 6);
    await world.saveFlag(flag);
    expect(world.me!.flag, flag);

    await world.createClan(name: 'Kuzey Kurtları', tag: 'kzy', flag: flag);
    await pumpEventQueue();
    expect(world.me!.clanTag, 'KZY');
    expect(world.clan?.leaderUid, world.uid);
    expect(world.clan?.inviteCode, hasLength(6));
    expect(world.clanMembers, hasLength(1));

    // Aynı etiket tekrar kullanılamaz (önce ayrıl → klan silinir → serbest).
    await world.leaveClan();
    expect(await repo.loadClan(world.clan?.id ?? 'yok'), isNull);

    // Fotoğraf: 800×600 PNG → 512×512 JPEG data: URL
    final png = img.encodePng(img.Image(width: 800, height: 600));
    await world.uploadPhoto(png);
    await pumpEventQueue();
    final url = world.me!.photoUrl!;
    expect(url, startsWith('data:image/jpeg;base64,'));
    final jpeg = base64Decode(url.substring(url.indexOf(',') + 1));
    final decoded = img.decodeJpg(jpeg)!;
    expect(decoded.width, 512);
    expect(decoded.height, 512);
    expect(jpeg.length, lessThanOrEqualTo(512 * 1024));
    expect(world.photoFor(world.uid, url), url);

    // Bozuk resim reddedilir.
    await world.uploadPhoto(Uint8List.fromList(List.filled(100, 7)));
    expect((await lastMessage()), contains('okunamadı'));
    world.dispose();
  });

  test(
    'menzilden çıkınca 3 pingte kuşatma durur; hızlı hareket reddedilir',
    () async {
      final (repo, world) = await boot();
      world.simulatePositionAt(start);
      await world.ensureLandmarksNear(start);
      await pumpEventQueue();
      final target = lm(repo, 'demo_seyir_terasi'); // bot-3, kulesiz
      // Başlangıçtan 420 m'yi 30 sn'de → tooFast
      await world.startSiege(target.id);
      now = now.add(const Duration(seconds: 30));
      world.simulatePositionAt(target.position);
      await world.pingNow();
      expect(world.siegeStatus?.state, SiegeState.tooFast);
      expect((await lastMessage()), contains('Araç'));
      // DESIGN §13: 10 dk araç soğuması; arada doğru yerden bile sayılmaz.
      now = now.add(const Duration(minutes: 5));
      await world.pingNow();
      expect(world.siegeStatus?.state, SiegeState.vehicleCooldown);
      // Soğuma bitince yürüyerek gelen kabul edilir.
      now = now.add(const Duration(minutes: 5));
      await world.pingNow();
      expect(world.siegeStatus?.state, SiegeState.capturing);
      // Uzaklaş: 3 ping menzil dışı → durur
      final away = LatLng(
        target.position.latitude + 150 / 111320,
        target.position.longitude,
      );
      world.simulatePositionAt(away);
      for (var i = 0; i < 3; i++) {
        now = now.add(const Duration(seconds: 30));
        await world.pingNow();
      }
      expect(world.isSieging, isFalse);
      expect((await lastMessage()), contains('Menzilden çıktın'));
      world.dispose();
    },
  );
}
