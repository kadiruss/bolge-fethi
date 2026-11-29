import 'dart:convert';

import 'package:bolge_fethi/core/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

/// JSON'dan geçirir (Firestore/SharedPreferences gibi: int/double, Map).
Map<String, dynamic> roundTrip(Map<String, dynamic> m) =>
    jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

void main() {
  final t0 = DateTime.fromMillisecondsSinceEpoch(1764331200000);
  const flag = FlagSpec(
    pattern: 'cross',
    colors: [0xFF112233, 0xFFFFFFFF, 0xFF000000],
    emblem: 'eagle',
  );

  test('FlagSpec toMap ↔ fromMap, eşitlik, Pro kontrolü', () {
    final back = FlagSpec.fromMap(roundTrip(flag.toMap()));
    expect(back, flag);
    expect(back!.hashCode, flag.hashCode);
    expect(flag.requiresPro, isTrue);
    expect(
      const FlagSpec(pattern: 'vertical', emblem: 'wolf').requiresPro,
      isFalse,
    );
    expect(FlagSpec.fromMap(null), isNull);
    // Hatalı renk sayısı → varsayılan renkler
    expect(
      FlagSpec.fromMap({
        'pattern': 'solid',
        'colors': [1, 2],
      })!.colors,
      const FlagSpec().colors,
    );
  });

  test('Tower toMap ↔ fromMap', () {
    final t = Tower(builderUid: 'u1', builtAt: t0, cost: 200);
    final back = Tower.fromMap(roundTrip(t.toMap()))!;
    expect(back.builderUid, 'u1');
    expect(back.builtAt, t0);
    expect(back.cost, 200);
    expect(back.level(t0.add(const Duration(hours: 3))), 4);
  });

  test('Siege toMap ↔ fromMap', () {
    final s = Siege(
      attackerUid: 'a',
      attackerClanId: 'c1',
      startedAt: t0,
      lastTickAt: t0.add(const Duration(seconds: 30)),
      progressSec: 30,
      participants: {'a': t0, 'b': t0.add(const Duration(seconds: 10))},
      defenders: {'d': t0},
    );
    final back = Siege.fromMap(roundTrip(s.toMap()))!;
    expect(back.attackerUid, 'a');
    expect(back.attackerClanId, 'c1');
    expect(back.startedAt, t0);
    expect(back.lastTickAt, s.lastTickAt);
    expect(back.progressSec, 30);
    expect(back.participants, s.participants);
    expect(back.defenders, s.defenders);
    expect(back.activeAttackers(t0.add(const Duration(seconds: 95))), 1);
  });

  test('Landmark toMap ↔ fromMap (tüm alanlar)', () {
    final l = Landmark(
      id: 'osm_node_1',
      name: 'Galata Kulesi',
      position: const LatLng(41.0256, 28.9742),
      tier: LandmarkTier.historic,
      radiusMeters: 100,
      region: '4102:2318',
      source: 'osm',
      ownerUid: 'u1',
      ownerName: 'Fatih',
      ownerPhotoUrl: 'https://x/y.jpg',
      ownerClanId: 'c1',
      ownerClanTag: 'ABC',
      ownerFlag: flag,
      capturedAt: t0,
      incomeSince: t0,
      protectedUntil: t0.add(const Duration(minutes: 15)),
      tower: Tower(builderUid: 'u1', builtAt: t0, cost: 200),
      siege: Siege(attackerUid: 'a', startedAt: t0, lastTickAt: t0),
    );
    final back = Landmark.fromMap(l.id, roundTrip(l.toMap()));
    expect(back.toMap(), l.toMap());
    expect(back.position, l.position);
    expect(back.ownerFlag, flag);
    expect(back.isProtected(t0), isTrue);

    // Boş alanlı (sahipsiz) yapı
    final bare = Landmark.fromMap('cur_x', {
      'name': 'Efes',
      'lat': 37.94,
      'lng': 27.34,
      'tier': 'legendary',
      'region': '1:1',
    });
    expect(bare.radiusMeters, 150);
    expect(bare.ownerUid, isNull);
    expect(bare.tower, isNull);
    expect(bare.siege, isNull);
  });

  test('Landmark.copyWith null ile alan temizler', () {
    final l = Landmark(
      id: 'a',
      name: 'A',
      position: const LatLng(1, 2),
      tier: LandmarkTier.local,
      radiusMeters: 60,
      region: '0:0',
      ownerUid: 'u',
      tower: Tower(builderUid: 'u', builtAt: t0, cost: 50),
    );
    final c = l.copyWith(tower: null, name: 'B');
    expect(c.tower, isNull);
    expect(c.ownerUid, 'u');
    expect(c.name, 'B');
    expect(l.copyWith().tower, isNotNull);
  });

  test('Clan toMap ↔ fromMap', () {
    const c = Clan(
      id: 'c1',
      name: 'Rüzgar Takımı',
      tag: 'RÜZ',
      flag: flag,
      leaderUid: 'u1',
      memberCount: 7,
      inviteCode: 'DEMO01',
    );
    final back = Clan.fromMap('c1', roundTrip(c.toMap()));
    expect(back.toMap(), c.toMap());
    expect(back.flag, flag);
  });

  test('Player toMap ↔ fromMap (v2 alanları)', () {
    const p = Player(
      uid: 'u1',
      name: 'Fatih',
      color: 0xFF1E88E5,
      isPro: true,
      totalCells: 3,
      weeklyCells: 2,
      weekKey: '2026-W48',
      totalDistanceMeters: 1234.5,
      coins: 990,
      clanId: 'c1',
      clanTag: 'ABC',
      flag: flag,
      photoUrl: 'https://x/y.jpg',
      photoHidden: true,
    );
    final back = Player.fromMap('u1', roundTrip(p.toMap()));
    expect(back.toMap(), p.toMap());
    expect(back.visiblePhotoUrl, isNull);
    expect(back.copyWith(clanId: null).clanId, isNull);
    expect(back.copyWith().clanId, 'c1');
  });

  test('SiegeStatus toMap ↔ fromMap', () {
    const s = SiegeStatus(
      state: SiegeState.waitingForMembers,
      activeAttackers: 1,
      requiredAttackers: 2,
      progressSec: 40,
      requiredSec: 300,
    );
    final back = SiegeStatus.fromMap(roundTrip(s.toMap()));
    expect(back.toMap(), s.toMap());
    expect(back.progress, closeTo(40 / 300, 1e-9));
  });
}
