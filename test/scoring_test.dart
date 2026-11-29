import 'package:bolge_fethi/core/economy/rules.dart';
import 'package:bolge_fethi/core/geo/cell_grid.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:bolge_fethi/data/local_game_repository.dart';
import 'package:bolge_fethi/state/world_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'game_flow_test.dart' show FakeLocation;

void main() {
  group('DESIGN §12 test vektörleri (TS ile aynı)', () {
    const unowned = CaptureRequirement(
      attackers: 1,
      duration: Duration(minutes: 2),
    );
    const noTower = CaptureRequirement(
      attackers: 1,
      duration: Duration(minutes: 3),
    );
    CaptureRequirement tower(int hours) {
      final level = GameRules.towerLevel(Duration(hours: hours));
      return CaptureRequirement(
        attackers: GameRules.requiredAttackers(level),
        duration: Duration(minutes: GameRules.siegeMinutes(level)),
      );
    }

    test('ele geçirme tablosu', () {
      const l = LandmarkTier.local;
      const h = LandmarkTier.historic;
      const g = LandmarkTier.legendary;
      expect(GameRules.capturePoints(l, unowned), 12);
      expect(GameRules.capturePoints(l, noTower), 13);
      expect(GameRules.capturePoints(l, tower(0)), 15);
      expect(GameRules.capturePoints(l, tower(6)), 80);
      expect(GameRules.capturePoints(l, tower(12)), 190);
      expect(GameRules.capturePoints(l, tower(100)), 250);
      expect(GameRules.capturePoints(h, unowned), 36);
      expect(GameRules.capturePoints(h, tower(6)), 240);
      expect(GameRules.capturePoints(h, tower(12)), 570);
      expect(GameRules.capturePoints(g, unowned), 120);
      expect(GameRules.capturePoints(g, tower(6)), 800);
      expect(GameRules.capturePoints(g, tower(100)), 2500);
    });

    test('savunma, elde tutma, koşu', () {
      expect(GameRules.defensePoints(LandmarkTier.legendary, tower(100)), 1250);
      expect(GameRules.defensePoints(LandmarkTier.local, noTower), 6);
      expect(
        GameRules.holdPoints(LandmarkTier.legendary, const Duration(hours: 3)),
        30,
      );
      expect(
        GameRules.holdPoints(LandmarkTier.historic, const Duration(hours: 30)),
        72,
      );
      expect(GameRules.runPoints(4370, 9), 21);
      expect(GameRules.runPoints(20000, 12), 100);
      expect(GameRules.runPoints(20000, 45), 0);
    });
  });

  group('demo modunda puan akışı ve sıralamalar', () {
    const start = LatLng(40.9900, 29.0270);
    late DateTime now;
    late SharedPreferences prefs;

    setUp(() async {
      now = DateTime(2026, 11, 30, 10); // pazartesi
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test(
      'hücre + ele geçirme + elde tutma + koşu puanı; haftalık/tüm/klan',
      () async {
        final repo = LocalGameRepository(prefs: prefs, clock: () => now);
        final uid = await repo.signIn();
        await repo.savePlayer(
          Player(uid: uid, name: 'Puan Avcısı', color: 0xFF1E88E5),
        );
        final world = WorldController(
          repo: repo,
          location: FakeLocation(start),
          clock: () => now,
        );
        await world.init(uid);
        await world.ensureLandmarksNear(start);
        final week = isoWeekKey(now);
        Player me() => world.me!;

        // 1) Hücreler: 3 boş = 3 puan
        await repo.claimCells(me(), [
          for (var i = 0; i < 3; i++)
            CellGrid.cellAt(
              LatLng(start.latitude + i * 0.0004, start.longitude),
            ),
        ]);
        await pumpEventQueue();
        expect(me().score, 3);

        // 2) Sahipsiz yapıyı ele geçir: tierÇarpanı × (10 + 1×2)
        final target = repo.allLandmarks.firstWhere((l) => l.ownerUid == null);
        now = now.add(const Duration(minutes: 10));
        world.simulatePositionAt(target.position);
        await world.startSiege(target.id);
        for (var i = 0; i < 8 && world.isSieging; i++) {
          now = now.add(const Duration(seconds: 30));
          await world.pingNow();
        }
        await pumpEventQueue();
        final capture = GameRules.capturePoints(
          target.tier,
          const CaptureRequirement(
            attackers: 1,
            duration: Duration(minutes: 2),
          ),
        );
        expect(me().score, 3 + capture);

        // 3) 3 saat tut → elde tutma puanı (gelirle birlikte)
        now = now.add(const Duration(hours: 3));
        await world.collectIncome();
        await pumpEventQueue();
        final hold = GameRules.holdPoints(
          target.tier,
          const Duration(hours: 3),
        );
        expect(me().score, 3 + capture + hold);
        expect(me().weeklyPointsFor(week), me().score);

        // 4) Sıralamalarda görünür; sıra hesaplanır
        final weekly = await repo.weeklyLeaderboard(week);
        expect(weekly.any((p) => p.uid == uid), isTrue);
        for (var i = 1; i < weekly.length; i++) {
          expect(
            weekly[i - 1].weeklyPointsFor(week),
            greaterThanOrEqualTo(weekly[i].weeklyPointsFor(week)),
          );
        }
        final rank = await repo.rankOf(me(), weekKey: week);
        expect(rank, weekly.indexWhere((p) => p.uid == uid) + 1);
        expect(
          (await repo.allTimeLeaderboard()).any((p) => p.uid == uid),
          isTrue,
        );

        // 5) Klana katılınca puanlar klana da yazılır
        await world.joinClan(LocalGameRepository.demoClanInviteCode);
        final before = (await repo.clanLeaderboard(week))
            .firstWhere((c) => c.id == LocalGameRepository.demoClanId)
            .weeklyPointsFor(week);
        await repo.claimCells(me(), [
          CellGrid.cellAt(LatLng(start.latitude - 0.004, start.longitude)),
        ]);
        final after = (await repo.clanLeaderboard(week))
            .firstWhere((c) => c.id == LocalGameRepository.demoClanId)
            .weeklyPointsFor(week);
        expect(after, before + GameRules.cellNewPoints);

        // 6) Yeni hafta: haftalık sıfırlanır, toplam kalır
        final total = me().score;
        now = now.add(const Duration(days: 7));
        final nextWeek = isoWeekKey(now);
        expect(me().weeklyPointsFor(nextWeek), 0);
        expect(me().score, total);
        world.dispose();
      },
    );
  });
}
