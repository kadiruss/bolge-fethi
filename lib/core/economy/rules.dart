import 'dart:math' as math;

import '../models/world.dart';

/// Oyun dengesi kuralları. `docs/DESIGN.md` ve `functions/src/rules.ts` ile
/// BİREBİR aynı olmalıdır. Sunucu yetkilidir; istemci bunları yalnızca
/// ekranda göstermek (tahmin) için kullanır.
class GameRules {
  const GameRules._();

  static const int maxIncomeHours = 24;
  static const double proIncomeMultiplier = 1.25;
  static const double towerRefundRatio = 0.5;
  static const int freeTowerLimit = 3;
  static const int proTowerLimit = 6;
  static const int maxTowerLevel = 24;
  static const int runRewardPerKm = 10;
  static const int maxRunRewardPerDay = 100;
  static const int maxClanMembers = 30;

  static const Duration pingInterval = Duration(seconds: 30);
  static const Duration presenceTimeout = Duration(seconds: 90);
  static const Duration siegeAbandonAfter = Duration(minutes: 10);
  static const Duration protectionAfterCapture = Duration(minutes: 15);
  static const double maxSpeedKmh = 30;

  // ---------------- Puan (DESIGN §12) ve araç (§13) ----------------

  static const int cellNewPoints = 1;
  static const int cellStealPoints = 2;
  static const int runPointsPerKm = 5;
  static const Duration vehicleCooldown = Duration(minutes: 10);

  static int tierMultiplier(LandmarkTier t) => switch (t) {
    LandmarkTier.local => 1,
    LandmarkTier.historic => 3,
    LandmarkTier.legendary => 10,
  };

  /// `tierÇarpanı × (10 + gerekenSaldıran × gerekenDakika)`
  static int capturePoints(LandmarkTier t, CaptureRequirement r) =>
      tierMultiplier(t) * (10 + r.attackers * r.duration.inMinutes);

  static int defensePoints(LandmarkTier t, CaptureRequirement r) =>
      capturePoints(t, r) ~/ 2;

  static int holdPointsPerHour(LandmarkTier t) => switch (t) {
    LandmarkTier.local => 1,
    LandmarkTier.historic => 3,
    LandmarkTier.legendary => 10,
  };

  /// Elde tutma puanı (gelir gibi en fazla 24 saat birikir).
  static int holdPoints(LandmarkTier t, Duration elapsed) {
    final hours = math.min(
      maxIncomeHours.toDouble(),
      math.max(0, elapsed.inMilliseconds) / Duration.millisecondsPerHour,
    );
    return (hours * holdPointsPerHour(t)).floor();
  }

  /// Koşu puanı: km başına 5, günlük sınır yok; ortalama > 30 km/s ise 0.
  static int runPoints(double meters, double avgKmh) {
    if (!(avgKmh <= maxSpeedKmh)) return 0;
    return (math.max(0, meters) / 1000 * runPointsPerKm).floor();
  }

  static int radiusMeters(LandmarkTier t) => switch (t) {
    LandmarkTier.local => 60,
    LandmarkTier.historic => 100,
    LandmarkTier.legendary => 150,
  };

  static int incomePerHour(LandmarkTier t) => switch (t) {
    LandmarkTier.local => 5,
    LandmarkTier.historic => 20,
    LandmarkTier.legendary => 100,
  };

  static int towerCost(LandmarkTier t) => switch (t) {
    LandmarkTier.local => 50,
    LandmarkTier.historic => 200,
    LandmarkTier.legendary => 1000,
  };

  static int towerLimit({required bool isPro}) =>
      isPro ? proTowerLimit : freeTowerLimit;

  /// `min(24, 1 + floor(saatAyakta))`
  static int towerLevel(Duration standing) => math.min(
    maxTowerLevel,
    1 + (standing.inMilliseconds / Duration.millisecondsPerHour).floor(),
  );

  /// `1 + floor((L-1)/6)` → 1..4
  static int requiredAttackers(int level) => 1 + ((level - 1) ~/ 6);

  /// `min(60, 5·L)` dakika
  static int siegeMinutes(int level) => math.min(60, 5 * level);

  static int towerRefund(int cost) => (cost * towerRefundRatio).floor();

  /// Bir yapının saatlik gelirinin [elapsed] süre için (24 saat sınırlı) karşılığı.
  /// Pro çarpanı burada DEĞİL, toplamda uygulanır: [applyPro].
  static int income(LandmarkTier tier, Duration elapsed) {
    final hours = math.min(
      maxIncomeHours.toDouble(),
      elapsed.inMilliseconds / Duration.millisecondsPerHour,
    );
    return (hours * incomePerHour(tier)).floor();
  }

  static int applyPro(int total, {required bool isPro}) =>
      isPro ? (total * proIncomeMultiplier).floor() : total;

  /// Koşu ödülü: km başına 10, günlük en fazla 100.
  static int runReward(double distanceMeters, {required int alreadyToday}) {
    final raw = (distanceMeters / 1000 * runRewardPerKm).floor();
    return math.max(0, math.min(raw, maxRunRewardPerDay - alreadyToday));
  }

  /// Simge yapıyı ele geçirmek için gerekenler.
  static CaptureRequirement captureRequirement(Landmark l, DateTime now) {
    if (l.ownerUid == null) {
      return const CaptureRequirement(
        attackers: 1,
        duration: Duration(minutes: 2),
      );
    }
    final tower = l.tower;
    if (tower == null) {
      return const CaptureRequirement(
        attackers: 1,
        duration: Duration(minutes: 3),
      );
    }
    final level = tower.level(now);
    return CaptureRequirement(
      attackers: requiredAttackers(level),
      duration: Duration(minutes: siegeMinutes(level)),
    );
  }
}

class CaptureRequirement {
  const CaptureRequirement({required this.attackers, required this.duration});

  final int attackers;
  final Duration duration;

  @override
  bool operator ==(Object other) =>
      other is CaptureRequirement &&
      other.attackers == attackers &&
      other.duration == duration;

  @override
  int get hashCode => Object.hash(attackers, duration);

  @override
  String toString() => 'CaptureRequirement($attackers kişi, $duration)';
}
