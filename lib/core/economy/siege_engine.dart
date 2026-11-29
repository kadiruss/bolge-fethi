import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../geo/cell_grid.dart';
import '../models/world.dart';
import 'rules.dart';

/// Tek bir `siegePing` isteği (sunucudaki callable'ın girdisi + oyuncu bilgisi).
class SiegePing {
  const SiegePing({
    required this.uid,
    required this.position,
    this.accuracyMeters = 10,
    this.time,
    this.clanId,
    this.clanTag,
    this.name,
    this.photoUrl,
    this.flag,
  });

  final String uid;
  final LatLng position;
  final double accuracyMeters;

  /// Ping zamanı; null ise motorun saati kullanılır.
  final DateTime? time;
  final String? clanId;

  // Ele geçirince yapıya yazılacak sahip bilgisi.
  final String? clanTag;
  final String? name;
  final String? photoUrl;

  /// Yapının üstünde gösterilecek bayrak (klan varsa klan bayrağı).
  final FlagSpec? flag;
}

/// [SiegeEngine.ping] sonucu.
class SiegeOutcome {
  const SiegeOutcome({
    required this.landmark,
    required this.status,
    this.changed = false,
    this.refundUid,
    this.refundAmount = 0,
    this.updateLastPosition = true,
  });

  /// Güncellenmiş yapı ([changed] false ise girdiyle aynı).
  final Landmark landmark;
  final SiegeStatus status;

  /// Yapı belgesi değişti mi (kaydedilmeli mi)?
  final bool changed;

  /// Ele geçirmede kule yıkıldıysa: iadeyi alacak kurucu ve miktar.
  final String? refundUid;
  final int refundAmount;

  /// false: ping hız nedeniyle reddedildi; oyuncunun son konumu
  /// (`users/{uid}.lastPos`) güncellenmemeli.
  final bool updateLastPosition;

  bool get captured => status.state == SiegeState.captured;
}

/// DESIGN.md §4 kuşatma kurallarının saf Dart uygulaması. Sunucudaki
/// `siegePing` ile aynı anlamlara sahiptir; demo deposu ve testler kullanır.
///
/// Kurallar (özet):
/// - Menzil: `yarıçap + min(doğruluk, 30)` → değilse `tooFar`.
/// - Son konumdan bu yana hız > 30 km/s → `tooFast` (son konum güncellenmez).
/// - Kendi/klanın yapısı → `ownLandmark`; aktif bir kuşatma varsa savunmacı
///   olarak kaydedilir (savunmacı pingi ilerletmez ve kuşatmayı canlı tutmaz).
/// - Koruma süresi → `protected`.
/// - 10 dk saldıran pingi gelmeyen kuşatma silinir.
/// - Gereken kişi ≥ 2 ise yalnızca kuşatmanın klanından aktif saldıranlar
///   sayılır. Başka bir grup sayıca üstünse kuşatmayı (sıfırdan) devralır.
/// - İlerleme her sayılan saldıran pinginde `min(45 sn, now - lastTickAt)`
///   kadar, yalnızca aktif saldıran ≥ gereken ve aktif savunmacı yokken artar.
/// - İlerleme ≥ süre → ele geçirildi: kule yıkılır (%50 iade kurana),
///   sahip = son ping'i atan, `incomeSince = now`, 15 dk koruma.
class SiegeEngine {
  SiegeEngine({DateTime Function()? clock}) : clock = clock ?? DateTime.now;

  final DateTime Function() clock;

  /// Tek bir tikte eklenebilecek en fazla ilerleme.
  static const maxTickSec = 45;

  /// Kabul edilen en kötü GPS doğruluğu payı (m).
  static const maxAccuracySlack = 30.0;

  /// [p], [l]'nin kuşatma menzilinde mi?
  static bool inRange(Landmark l, LatLng p, double accuracyMeters) {
    final slack = accuracyMeters.isNaN
        ? maxAccuracySlack
        : accuracyMeters.clamp(0, maxAccuracySlack).toDouble();
    return CellGrid.haversineMeters(l.position, p) <= l.radiusMeters + slack;
  }

  /// [from] → [to] arası hız (km/s).
  static double speedKmh(LatLng from, DateTime fromAt, LatLng to, DateTime at) {
    final meters = CellGrid.haversineMeters(from, to);
    final secs = at.difference(fromAt).inMilliseconds / 1000;
    if (secs <= 0) return meters < 1 ? 0 : double.infinity;
    return meters / secs * 3.6;
  }

  /// Bir ping'i işler.
  ///
  /// [lastPosition]/[lastPositionAt]: oyuncunun bir önceki kabul edilmiş
  /// konumu (hız kontrolü). [clanOf]: katılımcıların klan kimliği
  /// (ping atan oyuncu için [SiegePing.clanId] kullanılır).
  SiegeOutcome ping(
    Landmark l,
    SiegePing p, {
    LatLng? lastPosition,
    DateTime? lastPositionAt,
    String? Function(String uid)? clanOf,
  }) {
    final now = p.time ?? clock();
    final req = GameRules.captureRequirement(l, now);
    final requiredSec = req.duration.inSeconds;
    final clanOnly = req.attackers >= 2;

    String? clanFor(String uid) => uid == p.uid ? p.clanId : clanOf?.call(uid);

    SiegeStatus status(SiegeState state, Siege? s, {int? active}) =>
        SiegeStatus(
          state: state,
          activeAttackers:
              active ??
              (s == null
                  ? 0
                  : _counting(
                      s.participants,
                      now,
                      clanOnly: clanOnly,
                      groupClan: s.attackerClanId,
                      groupUid: s.attackerUid,
                      clanFor: clanFor,
                    )),
          requiredAttackers: req.attackers,
          progressSec: s?.progressSec ?? 0,
          requiredSec: requiredSec,
        );

    // 1) Menzil
    if (!inRange(l, p.position, p.accuracyMeters)) {
      return SiegeOutcome(
        landmark: l,
        status: status(SiegeState.tooFar, l.siege),
      );
    }
    // 2) Hız
    if (lastPosition != null &&
        lastPositionAt != null &&
        speedKmh(lastPosition, lastPositionAt, p.position, now) >
            GameRules.maxSpeedKmh) {
      return SiegeOutcome(
        landmark: l,
        status: status(SiegeState.tooFast, l.siege),
        updateLastPosition: false,
      );
    }

    // 3) Terk edilmiş kuşatmayı sil.
    var siege = l.siege;
    var discarded = false;
    if (siege != null &&
        now.difference(siege.lastTickAt) > GameRules.siegeAbandonAfter) {
      siege = null;
      discarded = true;
    }
    final base = discarded ? l.copyWith(siege: null) : l;

    // 4) Kendi yapım / klanımın yapısı: savunma.
    final friendly =
        l.ownerUid == p.uid ||
        (p.clanId != null &&
            l.ownerClanId != null &&
            l.ownerClanId == p.clanId);
    if (friendly) {
      if (siege == null) {
        return SiegeOutcome(
          landmark: base,
          status: status(SiegeState.ownLandmark, null),
          changed: discarded,
        );
      }
      final s = siege.copyWith(
        defenders: {..._prune(siege.defenders, now), p.uid: now},
      );
      return SiegeOutcome(
        landmark: base.copyWith(siege: s),
        status: status(SiegeState.ownLandmark, s),
        changed: true,
      );
    }

    // 5) Koruma
    if (l.isProtected(now)) {
      return SiegeOutcome(
        landmark: base,
        status: status(SiegeState.protected, siege),
        changed: discarded,
      );
    }

    // 6) Kuşatma başlat / katıl.
    if (siege == null) {
      siege = Siege(
        attackerUid: p.uid,
        attackerClanId: p.clanId,
        startedAt: now,
        lastTickAt: now,
        participants: {p.uid: now},
      );
      return _finish(base, siege, p, now, req, requiredSec, clanOnly, clanFor);
    }

    final participants = {..._prune(siege.participants, now), p.uid: now};
    siege = siege.copyWith(
      participants: participants,
      defenders: _prune(siege.defenders, now),
    );

    bool pingerCounts(Siege s) =>
        !clanOnly ||
        (s.attackerClanId != null
            ? p.clanId == s.attackerClanId
            : s.attackerUid == p.uid);

    if (!pingerCounts(siege)) {
      final siegeGroup = _counting(
        participants,
        now,
        clanOnly: true,
        groupClan: siege.attackerClanId,
        groupUid: siege.attackerUid,
        clanFor: clanFor,
      );
      final myGroup = _counting(
        participants,
        now,
        clanOnly: true,
        groupClan: p.clanId,
        groupUid: p.uid,
        clanFor: clanFor,
      );
      if (myGroup > siegeGroup) {
        // Sayıca üstün grup kuşatmayı sıfırdan devralır.
        siege = siege.copyWith(
          attackerUid: p.uid,
          attackerClanId: p.clanId,
          startedAt: now,
          lastTickAt: now,
          progressSec: 0,
        );
        return _finish(
          base,
          siege,
          p,
          now,
          req,
          requiredSec,
          clanOnly,
          clanFor,
        );
      }
      // Sayılmayan katılımcı: kaydedilir ama ilerletmez.
      return SiegeOutcome(
        landmark: base.copyWith(siege: siege),
        status: status(SiegeState.waitingForMembers, siege, active: myGroup),
        changed: true,
      );
    }

    // İlerleme tiki.
    final counting = _counting(
      participants,
      now,
      clanOnly: clanOnly,
      groupClan: siege.attackerClanId,
      groupUid: siege.attackerUid,
      clanFor: clanFor,
    );
    final defenders = siege.activeDefenders(now);
    final delta = math.max(
      0,
      math.min(maxTickSec, now.difference(siege.lastTickAt).inSeconds),
    );
    final gain = counting >= req.attackers && defenders == 0 ? delta : 0;
    siege = siege.copyWith(
      progressSec: siege.progressSec + gain,
      lastTickAt: now,
    );
    return _finish(base, siege, p, now, req, requiredSec, clanOnly, clanFor);
  }

  SiegeOutcome _finish(
    Landmark l,
    Siege s,
    SiegePing p,
    DateTime now,
    CaptureRequirement req,
    int requiredSec,
    bool clanOnly,
    String? Function(String) clanFor,
  ) {
    final counting = _counting(
      s.participants,
      now,
      clanOnly: clanOnly,
      groupClan: s.attackerClanId,
      groupUid: s.attackerUid,
      clanFor: clanFor,
    );
    final defenders = s.activeDefenders(now);

    if (s.progressSec >= requiredSec) {
      final tower = l.tower;
      final captured = l.copyWith(
        ownerUid: p.uid,
        ownerName: p.name,
        ownerPhotoUrl: p.photoUrl,
        ownerClanId: p.clanId,
        ownerClanTag: p.clanTag,
        ownerFlag: p.flag,
        capturedAt: now,
        incomeSince: now,
        protectedUntil: now.add(GameRules.protectionAfterCapture),
        tower: null,
        siege: null,
      );
      return SiegeOutcome(
        landmark: captured,
        status: SiegeStatus(
          state: SiegeState.captured,
          activeAttackers: counting,
          requiredAttackers: req.attackers,
          progressSec: s.progressSec,
          requiredSec: requiredSec,
        ),
        changed: true,
        refundUid: tower?.builderUid,
        refundAmount: tower == null ? 0 : GameRules.towerRefund(tower.cost),
      );
    }

    final state = defenders > 0
        ? SiegeState.contested
        : counting < req.attackers
        ? SiegeState.waitingForMembers
        : SiegeState.capturing;
    return SiegeOutcome(
      landmark: l.copyWith(siege: s),
      status: SiegeStatus(
        state: state,
        activeAttackers: counting,
        requiredAttackers: req.attackers,
        progressSec: s.progressSec,
        requiredSec: requiredSec,
      ),
      changed: true,
    );
  }

  /// Sayılan aktif saldıran sayısı.
  static int _counting(
    Map<String, DateTime> participants,
    DateTime now, {
    required bool clanOnly,
    required String? groupClan,
    required String groupUid,
    required String? Function(String) clanFor,
  }) {
    final active = [
      for (final e in participants.entries)
        if (now.difference(e.value) <= GameRules.presenceTimeout) e.key,
    ];
    if (!clanOnly) return active.length;
    if (groupClan == null) return active.contains(groupUid) ? 1 : 0;
    return active.where((uid) => clanFor(uid) == groupClan).length;
  }

  /// 10 dakikadan eski kayıtları atar (belge küçük kalsın).
  static Map<String, DateTime> _prune(Map<String, DateTime> m, DateTime now) =>
      {
        for (final e in m.entries)
          if (now.difference(e.value) <= GameRules.siegeAbandonAfter)
            e.key: e.value,
      };
}
