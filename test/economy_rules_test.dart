import 'package:bolge_fethi/core/economy/rules.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

/// DESIGN.md §11 test vektörleri (TS tarafında da aynen test edilir).
void main() {
  final now = DateTime(2026, 11, 28, 12);

  Landmark landmark({String? owner, Tower? tower}) => Landmark(
    id: 'x',
    name: 'X',
    position: const LatLng(41, 29),
    tier: LandmarkTier.local,
    radiusMeters: 60,
    region: '0:0',
    ownerUid: owner,
    tower: tower,
  );

  Duration hours(double h) =>
      Duration(milliseconds: (h * Duration.millisecondsPerHour).round());

  group('§11 test vektörleri', () {
    test('towerLevel(0 sa) = 1', () {
      expect(GameRules.towerLevel(Duration.zero), 1);
    });
    test('towerLevel(0.99 sa) = 1', () {
      expect(GameRules.towerLevel(hours(0.99)), 1);
    });
    test('towerLevel(5 sa) = 6', () {
      expect(GameRules.towerLevel(hours(5)), 6);
    });
    test('towerLevel(100 sa) = 24', () {
      expect(GameRules.towerLevel(hours(100)), 24);
    });
    test('requiredAttackers(L=1/6/7/12/13/24) = 1/1/2/2/3/4', () {
      expect([1, 6, 7, 12, 13, 24].map(GameRules.requiredAttackers).toList(), [
        1,
        1,
        2,
        2,
        3,
        4,
      ]);
    });
    test('siegeMinutes(L=1/5/12/24) = 5/25/60/60', () {
      expect([1, 5, 12, 24].map(GameRules.siegeMinutes).toList(), [
        5,
        25,
        60,
        60,
      ]);
    });
    test('captureRequirement(sahipsiz) = 1 kişi, 120 sn', () {
      expect(
        GameRules.captureRequirement(landmark(), now),
        const CaptureRequirement(
          attackers: 1,
          duration: Duration(seconds: 120),
        ),
      );
    });
    test('captureRequirement(sahipli, kulesiz) = 1 kişi, 180 sn', () {
      expect(
        GameRules.captureRequirement(landmark(owner: 'a'), now),
        const CaptureRequirement(
          attackers: 1,
          duration: Duration(seconds: 180),
        ),
      );
    });
    test('income(legendary, 3 sa, pro=false) = 300', () {
      final total = GameRules.income(LandmarkTier.legendary, hours(3));
      expect(GameRules.applyPro(total, isPro: false), 300);
    });
    test('income(local, 30 sa, pro=false) = 120 (24 sa sınırı)', () {
      final total = GameRules.income(LandmarkTier.local, hours(30));
      expect(GameRules.applyPro(total, isPro: false), 120);
    });
    test('income(historic, 2.5 sa) = floor(50) = 50', () {
      expect(GameRules.income(LandmarkTier.historic, hours(2.5)), 50);
    });
    test('toplam 300 (pro=true) = 375', () {
      expect(GameRules.applyPro(300, isPro: true), 375);
    });
    test('towerRefund(1000) / towerRefund(55) = 500 / 27', () {
      expect(GameRules.towerRefund(1000), 500);
      expect(GameRules.towerRefund(55), 27);
    });
    test('runReward(4.37 km, bugün 0) = 43', () {
      expect(GameRules.runReward(4370, alreadyToday: 0), 43);
    });
    test('runReward(20 km, bugün 70) = 30', () {
      expect(GameRules.runReward(20000, alreadyToday: 70), 30);
    });
  });

  group('ek kurallar', () {
    test('kuleli yapı: seviye 7 → 2 kişi, 35 dk', () {
      final l = landmark(
        owner: 'a',
        tower: Tower(
          builderUid: 'a',
          builtAt: now.subtract(const Duration(hours: 6)),
          cost: 50,
        ),
      );
      expect(l.tower!.level(now), 7);
      expect(
        GameRules.captureRequirement(l, now),
        const CaptureRequirement(attackers: 2, duration: Duration(minutes: 35)),
      );
    });
    test('seviye tablosu: yarıçap, gelir, kule maliyeti, limit', () {
      expect(LandmarkTier.values.map(GameRules.radiusMeters), [60, 100, 150]);
      expect(LandmarkTier.values.map(GameRules.incomePerHour), [5, 20, 100]);
      expect(LandmarkTier.values.map(GameRules.towerCost), [50, 200, 1000]);
      expect(GameRules.towerLimit(isPro: false), 3);
      expect(GameRules.towerLimit(isPro: true), 6);
    });
    test('pro çarpanı aşağı yuvarlanır; günlük ödül negatif olmaz', () {
      expect(GameRules.applyPro(7, isPro: true), 8); // 8.75 → 8
      expect(GameRules.runReward(5000, alreadyToday: 100), 0);
      expect(GameRules.runReward(5000, alreadyToday: 120), 0);
    });
    test('Landmark.pendingIncome: sahipsizde 0, 24 sa sınırı', () {
      expect(landmark().pendingIncome(now), 0);
      final owned = landmark(owner: 'a')
          .copyWith(incomeSince: now.subtract(const Duration(hours: 48)));
      expect(owned.pendingIncome(now), 120);
    });
  });
}
