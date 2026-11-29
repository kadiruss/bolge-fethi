import 'package:bolge_fethi/core/economy/rules.dart';
import 'package:bolge_fethi/core/economy/siege_engine.dart';
import 'package:bolge_fethi/core/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  const center = LatLng(40.9900, 29.0270);
  final t0 = DateTime(2026, 11, 28, 10);
  final engine = SiegeEngine(clock: () => t0);

  LatLng north(double meters) =>
      LatLng(center.latitude + meters / 111320, center.longitude);
  DateTime at(int sec) => t0.add(Duration(seconds: sec));

  Landmark landmark({
    LandmarkTier tier = LandmarkTier.local,
    String? owner,
    String? ownerClan,
    Tower? tower,
    DateTime? protectedUntil,
  }) => Landmark(
    id: 'lm',
    name: 'Eski Saat Kulesi',
    position: center,
    tier: tier,
    radiusMeters: GameRules.radiusMeters(tier),
    region: '0:0',
    ownerUid: owner,
    ownerName: owner,
    ownerClanId: ownerClan,
    capturedAt: owner == null ? null : t0.subtract(const Duration(hours: 3)),
    incomeSince: owner == null ? null : t0.subtract(const Duration(hours: 3)),
    tower: tower,
    protectedUntil: protectedUntil,
  );

  SiegePing ping(
    String uid,
    int sec, {
    String? clan,
    LatLng? pos,
    double acc = 5,
  }) => SiegePing(
    uid: uid,
    position: pos ?? center,
    accuracyMeters: acc,
    time: at(sec),
    clanId: clan,
    clanTag: clan?.toUpperCase(),
    name: 'Oyuncu $uid',
    photoUrl: 'https://p/$uid.jpg',
    flag: const FlagSpec(emblem: 'star'),
  );

  /// Ping'leri sırayla uygular; son sonucu döner.
  SiegeOutcome run(
    Landmark start,
    List<SiegePing> pings, {
    Map<String, String>? clans,
    List<SiegeState>? states,
  }) {
    var l = start;
    late SiegeOutcome out;
    for (final p in pings) {
      out = engine.ping(l, p, clanOf: (uid) => clans?[uid]);
      states?.add(out.status.state);
      l = out.landmark;
    }
    return out;
  }

  List<SiegePing> every30(String uid, int fromSec, int toSec, {String? clan}) =>
      [for (var s = fromSec; s <= toSec; s += 30) ping(uid, s, clan: clan)];

  test('sahipsiz yapı tek başına 2 dakikada ele geçirilir', () {
    final states = <SiegeState>[];
    final first = engine.ping(landmark(), ping('a', 0));
    expect(first.status.state, SiegeState.capturing);
    expect(first.status.progressSec, 0);
    expect(first.status.requiredSec, 120);
    expect(first.landmark.siege!.attackerUid, 'a');

    final before = run(landmark(), every30('a', 0, 90), states: states);
    expect(before.status.state, SiegeState.capturing);
    expect(before.status.progressSec, 90);

    final out = run(landmark(), every30('a', 0, 120), states: states);
    expect(out.captured, isTrue);
    final l = out.landmark;
    expect(l.ownerUid, 'a');
    expect(l.ownerName, 'Oyuncu a');
    expect(l.ownerPhotoUrl, 'https://p/a.jpg');
    expect(l.ownerFlag, const FlagSpec(emblem: 'star'));
    expect(l.capturedAt, at(120));
    expect(l.incomeSince, at(120));
    expect(l.protectedUntil, at(120).add(const Duration(minutes: 15)));
    expect(l.siege, isNull);
    expect(l.tower, isNull);
    expect(out.refundUid, isNull);
  });

  test('sahipli kulesiz yapı 3 dakika sürer, eski gelir yanar', () {
    final start = landmark(owner: 'o');
    expect(run(start, every30('a', 0, 150)).status.state, SiegeState.capturing);
    final out = run(start, every30('a', 0, 180, clan: 'k'));
    expect(out.captured, isTrue);
    expect(out.status.requiredSec, 180);
    expect(out.landmark.ownerUid, 'a');
    expect(out.landmark.ownerClanId, 'k');
    expect(out.landmark.ownerClanTag, 'K');
    expect(out.landmark.pendingIncome(at(180)), 0);
  });

  test('ilerleme tik başına en fazla 45 sn artar', () {
    final out = run(landmark(), [ping('a', 0), ping('a', 100)]);
    expect(out.status.progressSec, 45);
  });

  group('seviye 7 kule (2 kişi, 35 dk)', () {
    final tower = Tower(
      builderUid: 'o',
      builtAt: t0.subtract(const Duration(hours: 6)),
      cost: 50,
    );
    final start = landmark(owner: 'o', ownerClan: 'def', tower: tower);
    final clans = {'a': 'A', 'c': 'A', 'b': 'B', 'o': 'def'};

    test('tek saldıran bekler; farklı klandan gelen sayılmaz', () {
      var out = run(start, [ping('a', 0, clan: 'A')], clans: clans);
      expect(out.status.state, SiegeState.waitingForMembers);
      expect(out.status.requiredAttackers, 2);
      expect(out.status.activeAttackers, 1);
      expect(out.status.requiredSec, 35 * 60);

      out = run(start, [
        ping('a', 0, clan: 'A'),
        ping('b', 10, clan: 'B'),
        ping('a', 30, clan: 'A'),
        ping('b', 40, clan: 'B'),
        ping('a', 60, clan: 'A'),
      ], clans: clans);
      expect(out.status.state, SiegeState.waitingForMembers);
      expect(out.status.activeAttackers, 1);
      expect(out.status.progressSec, 0);
      expect(out.landmark.siege!.attackerClanId, 'A');
    });

    test('aynı klandan 2 kişi 35 dk sonunda alır, kurana %50 iade', () {
      final pings = <SiegePing>[];
      for (var s = 0; s <= 35 * 60 + 30; s += 30) {
        pings
          ..add(ping('a', s, clan: 'A'))
          ..add(ping('c', s + 5, clan: 'A'));
      }
      var l = start;
      SiegeOutcome? captured;
      for (final p in pings) {
        final out = engine.ping(l, p, clanOf: (u) => clans[u]);
        l = out.landmark;
        if (out.captured) {
          captured = out;
          break;
        }
        if (p.uid == 'c' && p.time!.isAfter(at(30))) {
          expect(out.status.state, SiegeState.capturing);
          expect(out.status.activeAttackers, 2);
        }
      }
      expect(captured, isNotNull);
      expect(captured!.landmark.ownerClanId, 'A');
      expect(captured.landmark.tower, isNull);
      expect(captured.refundUid, 'o');
      expect(captured.refundAmount, 25);
      // 2100 sn ilerleme: ilk ping 0, sonra her 30 sn'de 30 sn.
      expect(
        captured.status.progressSec,
        greaterThanOrEqualTo(captured.status.requiredSec),
      );
    });

    test('klansız başlatan gidince sayıca üstün klan kuşatmayı devralır', () {
      final out = run(start, [
        ping('x', 0),
        ping('a', 200, clan: 'A'),
        ping('c', 205, clan: 'A'),
      ], clans: clans);
      final siege = out.landmark.siege!;
      expect(siege.attackerClanId, 'A');
      expect(siege.attackerUid, 'a');
      // Devralma 200. sn'de sıfırdan başladı; c'nin pingi +5 sn ekledi.
      expect(siege.startedAt, at(200));
      expect(siege.progressSec, 5);
      expect(out.status.activeAttackers, 2);
      expect(out.status.state, SiegeState.capturing);
    });
  });

  test('savunmacı varken sayaç durur (contested)', () {
    final start = landmark(owner: 'o', ownerClan: 'def');
    final clans = {'o': 'def', 'm': 'def'};
    final states = <SiegeState>[];
    final out = run(
      start,
      [
        ping('a', 0),
        ping('a', 30), // 30
        ping('o', 40, clan: 'def'), // savunmacı kaydedildi
        ping('a', 60), // contested
        ping('m', 70, clan: 'def'), // klan üyesi de savunur
        ping('a', 90), // contested
        ping('a', 180), // savunmacılar 90 sn'den eski → capturing, +45
      ],
      clans: clans,
      states: states,
    );
    expect(states, [
      SiegeState.capturing,
      SiegeState.capturing,
      SiegeState.ownLandmark,
      SiegeState.contested,
      SiegeState.ownLandmark,
      SiegeState.contested,
      SiegeState.capturing,
    ]);
    expect(out.status.progressSec, 75);
    expect(out.landmark.siege!.defenders.keys, containsAll(['o', 'm']));
  });

  test('10 dk ping gelmezse kuşatma sıfırlanır', () {
    final out = run(landmark(), [
      ping('a', 0),
      ping('a', 30),
      ping('a', 60),
      ping('a', 60 + 601),
    ]);
    expect(out.status.progressSec, 0);
    expect(out.landmark.siege!.startedAt, at(661));
    // Sahip pingi de terk edilmiş kuşatmayı temizler.
    final own = engine.ping(
      landmark(owner: 'o').copyWith(
        siege: Siege(attackerUid: 'a', startedAt: t0, lastTickAt: t0),
      ),
      ping('o', 700),
    );
    expect(own.status.state, SiegeState.ownLandmark);
    expect(own.changed, isTrue);
    expect(own.landmark.siege, isNull);
  });

  test('kuleli yapı ele geçirilince kurana %50 iade (seviye 1, 5 dk)', () {
    final start = landmark(
      tier: LandmarkTier.historic,
      owner: 'o',
      tower: Tower(builderUid: 'builder', builtAt: t0, cost: 200),
    );
    expect(run(start, every30('a', 0, 270)).status.state, SiegeState.capturing);
    final out = run(start, every30('a', 0, 300));
    expect(out.captured, isTrue);
    expect(out.refundUid, 'builder');
    expect(out.refundAmount, 100);
    expect(out.landmark.tower, isNull);
  });

  test('menzil: yarıçap + min(doğruluk, 30)', () {
    expect(
      engine.ping(landmark(), ping('a', 0, pos: north(70))).status.state,
      SiegeState.tooFar,
    );
    expect(
      engine
          .ping(landmark(), ping('a', 0, pos: north(80), acc: 25))
          .status
          .state,
      SiegeState.capturing,
    );
    final far = engine.ping(landmark(), ping('a', 0, pos: north(95), acc: 200));
    expect(far.status.state, SiegeState.tooFar);
    expect(far.changed, isFalse);
    expect(far.updateLastPosition, isTrue);
  });

  test('son konumdan bu yana > 30 km/s → tooFast', () {
    final out = engine.ping(
      landmark(),
      ping('a', 30),
      lastPosition: north(1000), // 1 km / 30 sn = 120 km/s
      lastPositionAt: at(0),
    );
    expect(out.status.state, SiegeState.tooFast);
    expect(out.updateLastPosition, isFalse);
    expect(out.changed, isFalse);
    final ok = engine.ping(
      landmark(),
      ping('a', 30),
      lastPosition: north(100), // 12 km/s
      lastPositionAt: at(0),
    );
    expect(ok.status.state, SiegeState.capturing);
  });

  test('koruma süresinde kuşatma başlamaz', () {
    final out = engine.ping(
      landmark(owner: 'o', protectedUntil: at(300)),
      ping('a', 0),
    );
    expect(out.status.state, SiegeState.protected);
    expect(out.landmark.siege, isNull);
    expect(out.changed, isFalse);
    // Koruma bitince başlar.
    expect(
      engine
          .ping(landmark(owner: 'o', protectedUntil: at(300)), ping('a', 301))
          .status
          .state,
      SiegeState.capturing,
    );
  });

  test('kendi yapın ve klanının yapısı kuşatılamaz', () {
    final own = engine.ping(landmark(owner: 'a'), ping('a', 0));
    expect(own.status.state, SiegeState.ownLandmark);
    expect(own.changed, isFalse);
    expect(own.landmark.siege, isNull);

    final clanMate = engine.ping(
      landmark(owner: 'o', ownerClan: 'K'),
      ping('a', 0, clan: 'K'),
    );
    expect(clanMate.status.state, SiegeState.ownLandmark);
    expect(clanMate.landmark.siege, isNull);

    // Kendi yapım koruma altındayken de "ownLandmark".
    expect(
      engine
          .ping(landmark(owner: 'a', protectedUntil: at(600)), ping('a', 0))
          .status
          .state,
      SiegeState.ownLandmark,
    );
  });
}
