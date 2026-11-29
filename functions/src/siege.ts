/**
 * Kuşatma motoru (DESIGN §4). SAF fonksiyon: Firestore'a dokunmaz; `siegePing`
 * callable'ı bunu bir transaction içinde çağırır ve sonucu yazar.
 *
 * Yorum/varsayımlar (DESIGN'da açık olmayan noktalar):
 * - İlerleme yalnızca *sayılan* saldıranın ping'iyle ilerler. Ping'ler arası süre
 *   en fazla `maxTickMs` (45 sn) sayılır: bağlantı kopması bedava ilerleme vermez.
 * - `lastTickAt` = sayılan son saldıran ping'i. 10 dk geçerse kuşatma terk
 *   edilmiş sayılır ve bir sonraki ping'de silinir / yeniden başlar.
 * - Savunmacı ping'i ilerlemeyi ilerletmez; yalnızca `defenders`'a yazılır.
 *   Bir sonraki saldıran ping'inde aktif savunmacı varsa o aralık sayılmaz.
 * - Gereken ≥ 2 ise yalnızca `siege.attackerClanId` klanının üyeleri sayılır.
 *   Kuşatan klandan aktif kimse kalmadıysa başka klandan gelen oyuncu kuşatmayı
 *   devralır (ilerleme sıfırlanır). Aksi halde yabancı oyuncu `contested` alır.
 * - Hız kontrolü: son konum 30 dk'dan eskiyse yapılmaz (uçakla seyahat eden
 *   oyuncu kilitlenmesin). GPS doğruluğu (≤30 m) mesafeden düşülür; reddedilen
 *   (`tooFast`) ping son konumu GÜNCELLEMEZ (ışınlanma tek ping'le aklanmasın).
 * - Son konum (`lastPos`) gizlilik nedeniyle herkese açık `users` belgesinde
 *   değil, yalnızca sunucunun okuduğu `userPrivate/{uid}` belgesinde tutulur.
 */
import {
  FlagSpec,
  LandmarkTier,
  TowerDoc,
  captureRequirement,
  haversineMeters,
  maxAccuracyBonusM,
  parseTier,
  radiusMeters,
  maxSpeedKmh,
  presenceTimeoutMs,
  protectionAfterCaptureMs,
  siegeAbandonAfterMs,
  siegeNotifyThrottleMs,
  towerRefund,
  capturePoints,
  defensePoints,
  holdPoints,
  minDefenseActiveSec,
  vehicleCooldownMs,
  CaptureRequirement,
} from "./rules";

export const maxTickMs = 45_000;
/** Bundan eski son konum hız kontrolünde kullanılmaz. */
export const speedCheckWindowMs = 30 * 60_000;

export interface SiegeDoc {
  attackerUid: string;
  attackerClanId: string | null;
  startedAt: number;
  lastTickAt: number;
  progressSec: number;
  participants: Record<string, number>;
  defenders: Record<string, number>;
  /** DESIGN §12: kuşatma sırasında toplam aktif saniyeler (savunma puanı için). */
  attackerActiveSec?: Record<string, number>;
  defenderActiveSec?: Record<string, number>;
  /** Kuşatma başladığındaki gereksinim (savunma puanı bununla hesaplanır). */
  startReq?: CaptureRequirement;
}

export interface LandmarkState {
  id: string;
  name: string;
  lat: number;
  lng: number;
  tier: LandmarkTier;
  radiusM: number;
  ownerUid?: string | null;
  ownerClanId?: string | null;
  protectedUntil?: number | null;
  incomeSince?: number | null;
  tower?: TowerDoc | null;
  siege?: SiegeDoc | null;
  /** Son "saldırı altında" bildirimi (sunucu iç alanı). */
  siegeNotifiedAt?: number | null;
}

export interface LastPos {
  lat: number;
  lng: number;
  at: number;
}

export interface PlayerState {
  uid: string;
  name: string;
  clanId?: string | null;
  clanTag?: string | null;
  /** Oyuncunun kendi bayrağı. */
  flag?: FlagSpec | null;
  /** Klan bayrağı (klan varsa yapıda bu gösterilir). */
  clanFlag?: FlagSpec | null;
  photoUrl?: string | null;
  photoHidden?: boolean;
  lastPos?: LastPos | null;
  /** DESIGN §13: bu zamana kadar ping'ler reddedilir. */
  vehicleCooldownUntil?: number | null;
}

export interface Ping {
  lat: number;
  lng: number;
  accuracy: number;
}

export type SiegeStateName =
  | "capturing"
  | "contested"
  | "waitingForMembers"
  | "captured"
  | "tooFar"
  | "tooFast"
  | "protected"
  | "vehicleCooldown"
  | "ownLandmark";

export interface SiegeStatus {
  state: SiegeStateName;
  activeAttackers: number;
  requiredAttackers: number;
  progressSec: number;
  requiredSec: number;
}

export interface PlayerUpdate {
  uid: string;
  coinsDelta?: number;
  lastPos?: LastPos;
  vehicleCooldownUntil?: number;
}

export interface ScoreAward {
  uid: string;
  points: number;
  reason: "capture" | "hold";
}

export interface DefenseAward {
  landmarkId: string;
  defenderUid: string;
  attackerUid: string;
  points: number;
}

export type SiegeEvent =
  | { type: "siegeStarted"; ownerUid: string; landmarkId: string; landmarkName: string; attackerName: string }
  | { type: "captured"; ownerUid: string; landmarkId: string; landmarkName: string; attackerName: string };

export interface PingResult {
  /** Yapıya merge ile yazılacak alanlar; null = yazma yok. */
  landmarkUpdate: Record<string, unknown> | null;
  playerUpdates: PlayerUpdate[];
  status: SiegeStatus;
  events: SiegeEvent[];
  /** Ele geçirmede verilecek puanlar. */
  scores?: ScoreAward[];
  /** Bu ping sırasında terk edilmiş bulunan kuşatma (savunma puanı için). */
  abandoned?: SiegeDoc;
}

/** Aktif kalınan süreyi biriktirir: önceki ping ≤ 90 sn önceyse aradaki süre (≤ 45 sn). */
function accrue(
  sec: Record<string, number>,
  prevPing: number | undefined,
  uid: string,
  now: number,
): Record<string, number> {
  if (prevPing == null || now - prevPing > presenceTimeoutMs) return sec;
  const add = Math.floor(Math.min(maxTickMs, Math.max(0, now - prevPing)) / 1000);
  return { ...sec, [uid]: (sec[uid] ?? 0) + add };
}

/**
 * DESIGN §12: terk edilen (el değiştirmeden biten) kuşatmanın savunma puanları.
 * Çift/bekleme (günde 1 ikili, yapı başına 6 sa) kontrolleri Firestore'da yapılır.
 */
export function defenseAwards(landmark: LandmarkState, siege: SiegeDoc): DefenseAward[] {
  const attackSec = Object.values(siege.attackerActiveSec ?? {}).reduce((a, b) => a + b, 0);
  if (attackSec < minDefenseActiveSec) return [];
  const points = defensePoints(landmark.tier, siege.startReq ?? { attackers: 1, durationSec: 120 });
  return Object.entries(siege.defenderActiveSec ?? {})
    .filter(([uid, sec]) => sec >= minDefenseActiveSec && uid !== siege.attackerUid)
    .map(([defenderUid]) => ({
      landmarkId: landmark.id,
      defenderUid,
      attackerUid: siege.attackerUid,
      points,
    }));
}

/** 10 dk'dan eski ping kayıtlarını atar (harita sınırsız büyümesin). */
function prune(m: Record<string, number>, now: number): Record<string, number> {
  const out: Record<string, number> = {};
  for (const [uid, t] of Object.entries(m)) if (now - t <= siegeAbandonAfterMs) out[uid] = t;
  return out;
}

function countActive(m: Record<string, number>, now: number, filter?: (uid: string) => boolean) {
  let n = 0;
  for (const [uid, t] of Object.entries(m)) {
    if (now - t <= presenceTimeoutMs && (!filter || filter(uid))) n++;
  }
  return n;
}

/**
 * @param clanOf Kuşatmadaki diğer katılımcıların klanları (uid → clanId|null).
 *   Gereken saldıran ≥ 2 iken aynı klandan olanları saymak için kullanılır.
 *   Pinger'ın klanı `player.clanId`'den alınır.
 */
function applyPingInner(
  landmark: LandmarkState,
  ping: Ping,
  player: PlayerState,
  now: number,
  clanOf: Record<string, string | null | undefined> = {},
): PingResult {
  const req = captureRequirement(landmark, now);
  const accuracyBonus = Math.min(Math.max(0, ping.accuracy || 0), maxAccuracyBonusM);
  const pos: LastPos = { lat: ping.lat, lng: ping.lng, at: now };
  const status = (state: SiegeStateName, s: SiegeDoc | null, active = 0): SiegeStatus => ({
    state,
    activeAttackers: active,
    requiredAttackers: req.attackers,
    progressSec: s?.progressSec ?? 0,
    requiredSec: req.durationSec,
  });

  // 0) Araç soğuması (DESIGN §13).
  if (player.vehicleCooldownUntil && now < player.vehicleCooldownUntil) {
    return { landmarkUpdate: null, playerUpdates: [], status: status("vehicleCooldown", null), events: [] };
  }

  // 1) Hız kontrolü (son konumdan bu yana).
  const last = player.lastPos;
  if (last && now - last.at <= speedCheckWindowMs && now > last.at - 1000) {
    const dt = Math.max(1, (now - last.at) / 1000);
    const dist = Math.max(0, haversineMeters(last.lat, last.lng, ping.lat, ping.lng) - accuracyBonus);
    if ((dist / dt) * 3.6 > maxSpeedKmh) {
      return {
        landmarkUpdate: null,
        playerUpdates: [{ uid: player.uid, vehicleCooldownUntil: now + vehicleCooldownMs }],
        status: status("tooFast", null),
        events: [],
      };
    }
  }
  const playerUpdates: PlayerUpdate[] = [{ uid: player.uid, lastPos: pos }];

  // 2) Menzil.
  const dist = haversineMeters(landmark.lat, landmark.lng, ping.lat, ping.lng);
  if (dist > landmark.radiusM + accuracyBonus) {
    return { landmarkUpdate: null, playerUpdates, status: status("tooFar", null), events: [] };
  }

  // 3) Mevcut kuşatma (terk edildiyse yok say).
  let siege: SiegeDoc | null = landmark.siege ?? null;
  let siegeCleared = false;
  if (siege && now - siege.lastTickAt > siegeAbandonAfterMs) {
    siege = null;
    siegeCleared = true;
  }
  const clearOnly = (): Record<string, unknown> | null => (siegeCleared ? { siege: null } : null);

  // 4) Savunmacı: sahip veya sahibin klanı.
  const isDefender =
    !!landmark.ownerUid &&
    (landmark.ownerUid === player.uid ||
      (!!landmark.ownerClanId && player.clanId === landmark.ownerClanId));
  const clanOfUid = (uid: string) => (uid === player.uid ? player.clanId ?? null : clanOf[uid] ?? null);
  const counts = (s: SiegeDoc, uid: string) =>
    req.attackers < 2 || (!!s.attackerClanId && clanOfUid(uid) === s.attackerClanId);

  if (isDefender) {
    if (!siege) {
      return { landmarkUpdate: clearOnly(), playerUpdates, status: status("ownLandmark", null), events: [] };
    }
    const s: SiegeDoc = {
      ...siege,
      participants: prune(siege.participants, now),
      defenders: { ...prune(siege.defenders, now), [player.uid]: now },
      defenderActiveSec: accrue(siege.defenderActiveSec ?? {}, siege.defenders[player.uid], player.uid, now),
    };
    return {
      landmarkUpdate: { siege: s },
      playerUpdates,
      status: status("ownLandmark", s, countActive(s.participants, now, (u) => counts(s, u))),
      events: [],
    };
  }

  // 5) Koruma süresi: yeni kuşatma başlamaz.
  if (!siege && landmark.protectedUntil && now < landmark.protectedUntil) {
    return { landmarkUpdate: clearOnly(), playerUpdates, status: status("protected", null), events: [] };
  }

  const events: SiegeEvent[] = [];
  const update: Record<string, unknown> = {};
  const startSiege = (): SiegeDoc => {
    if (
      landmark.ownerUid &&
      (!landmark.siegeNotifiedAt || now - landmark.siegeNotifiedAt >= siegeNotifyThrottleMs)
    ) {
      events.push({
        type: "siegeStarted",
        ownerUid: landmark.ownerUid,
        landmarkId: landmark.id,
        landmarkName: landmark.name,
        attackerName: player.name,
      });
      update.siegeNotifiedAt = now;
    }
    return {
      attackerUid: player.uid,
      attackerClanId: player.clanId ?? null,
      startedAt: now,
      lastTickAt: now,
      progressSec: 0,
      participants: { [player.uid]: now },
      defenders: {},
      attackerActiveSec: {},
      defenderActiveSec: {},
      startReq: req,
    };
  };

  // 6) Saldıran.
  let s: SiegeDoc;
  let fresh = false;
  if (!siege) {
    s = startSiege();
    fresh = true;
  } else {
    s = {
      ...siege,
      participants: { ...prune(siege.participants, now), [player.uid]: now },
      defenders: prune(siege.defenders, now),
    };
    if (counts(s, player.uid)) {
      s.attackerActiveSec = accrue(siege.attackerActiveSec ?? {}, siege.participants[player.uid], player.uid, now);
    }
    if (!counts(s, player.uid)) {
      const othersActive = countActive(s.participants, now, (u) => u !== player.uid && counts(s, u));
      if (othersActive === 0 && player.clanId) {
        // Kuşatan klandan kimse kalmadı: bu oyuncunun klanı devralır.
        s = startSiege();
        fresh = true;
      } else {
        // Başka bir klanın kuşatmasına yabancı: kaydedilir ama sayılmaz.
        update.siege = s;
        const state: SiegeStateName = othersActive > 0 ? "contested" : "waitingForMembers";
        return {
          landmarkUpdate: update,
          playerUpdates,
          status: status(state, s, othersActive),
          events,
        };
      }
    }
  }

  const activeAttackers = countActive(s.participants, now, (u) => counts(s, u));
  const activeDefenders = countActive(s.defenders, now);
  const enough = activeAttackers >= req.attackers;

  if (!fresh) {
    const elapsedMs = Math.min(maxTickMs, Math.max(0, now - s.lastTickAt));
    if (enough && activeDefenders === 0) {
      s.progressSec = s.progressSec + Math.floor(elapsedMs / 1000);
    }
    s.lastTickAt = now;
  }

  if (enough && activeDefenders === 0 && s.progressSec >= req.durationSec) {
    // 7) Ele geçirildi.
    if (landmark.tower) {
      playerUpdates.push({ uid: landmark.tower.builderUid, coinsDelta: towerRefund(landmark.tower.cost) });
    }
    if (landmark.ownerUid) {
      events.push({
        type: "captured",
        ownerUid: landmark.ownerUid,
        landmarkId: landmark.id,
        landmarkName: landmark.name,
        attackerName: player.name,
      });
    }
    // DESIGN §12: aktif ve sayılan her saldırana tam ele geçirme puanı;
    // eski sahibe toplanmamış elde tutma puanı.
    const pts = capturePoints(landmark.tier, req);
    const scores: ScoreAward[] = Object.entries(s.participants)
      .filter(([u, t]) => now - t <= presenceTimeoutMs && counts(s, u))
      .map(([u]) => ({ uid: u, points: pts, reason: "capture" as const }));
    if (landmark.ownerUid && landmark.incomeSince != null) {
      const hold = holdPoints(landmark.tier, now - landmark.incomeSince);
      if (hold > 0) scores.push({ uid: landmark.ownerUid, points: hold, reason: "hold" });
    }
    const captured: Record<string, unknown> = {
      ...update,
      ownerUid: player.uid,
      ownerName: player.name,
      ownerPhotoUrl: player.photoHidden ? null : player.photoUrl ?? null,
      ownerClanId: player.clanId ?? null,
      ownerClanTag: player.clanId ? player.clanTag ?? null : null,
      ownerFlag: (player.clanId ? player.clanFlag : null) ?? player.flag ?? null,
      capturedAt: now,
      incomeSince: now,
      protectedUntil: now + protectionAfterCaptureMs,
      tower: null,
      siege: null,
    };
    return {
      landmarkUpdate: captured,
      playerUpdates,
      status: {
        state: "captured",
        activeAttackers,
        requiredAttackers: req.attackers,
        progressSec: s.progressSec,
        requiredSec: req.durationSec,
      },
      events,
      scores,
    };
  }

  update.siege = s;
  const state: SiegeStateName = !enough
    ? "waitingForMembers"
    : activeDefenders > 0
      ? "contested"
      : "capturing";
  return { landmarkUpdate: update, playerUpdates, status: status(state, s, activeAttackers), events };
}

/** Kuşatma ping'i. Terk edilmiş bir kuşatma bulunduysa `abandoned` olarak döner. */
export function applyPing(
  landmark: LandmarkState,
  ping: Ping,
  player: PlayerState,
  now: number,
  clanOf: Record<string, string | null | undefined> = {},
): PingResult {
  const r = applyPingInner(landmark, ping, player, now, clanOf);
  const stale = landmark.siege && now - landmark.siege.lastTickAt > siegeAbandonAfterMs;
  // Yalnızca ping kuşatmayı gerçekten temizlediyse (menzil içi, araç değil) terk sayılır.
  if (stale && r.landmarkUpdate && "siege" in r.landmarkUpdate) r.abandoned = landmark.siege!;
  return r;
}

// ---------------------------------------------------------------------------
// Firestore belgesi → durum (savunmacı ayrıştırma; bozuk alanlar yok sayılır)
// ---------------------------------------------------------------------------

const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);
const str = (v: unknown): string | null => (typeof v === "string" ? v : null);

function times(v: unknown): Record<string, number> {
  const out: Record<string, number> = {};
  if (v && typeof v === "object") {
    for (const [k, t] of Object.entries(v as Record<string, unknown>)) {
      const n = num(t);
      if (n != null) out[k] = n;
    }
  }
  return out;
}

export function towerFromDoc(v: unknown): TowerDoc | null {
  if (!v || typeof v !== "object") return null;
  const m = v as Record<string, unknown>;
  const builderUid = str(m.builderUid);
  const builtAt = num(m.builtAt);
  const cost = num(m.cost);
  return builderUid && builtAt != null && cost != null ? { builderUid, builtAt, cost } : null;
}

export function siegeFromDoc(v: unknown): SiegeDoc | null {
  if (!v || typeof v !== "object") return null;
  const m = v as Record<string, unknown>;
  const attackerUid = str(m.attackerUid);
  const startedAt = num(m.startedAt);
  const lastTickAt = num(m.lastTickAt);
  if (!attackerUid || startedAt == null || lastTickAt == null) return null;
  return {
    attackerUid,
    attackerClanId: str(m.attackerClanId),
    startedAt,
    lastTickAt,
    progressSec: num(m.progressSec) ?? 0,
    participants: times(m.participants),
    defenders: times(m.defenders),
    attackerActiveSec: times(m.attackerActiveSec),
    defenderActiveSec: times(m.defenderActiveSec),
    startReq: reqFromDoc(m.startReq) ?? { attackers: 1, durationSec: 120 },
  };
}

function reqFromDoc(v: unknown): CaptureRequirement | null {
  if (!v || typeof v !== "object") return null;
  const m = v as Record<string, unknown>;
  const attackers = num(m.attackers);
  const durationSec = num(m.durationSec);
  return attackers != null && durationSec != null ? { attackers, durationSec } : null;
}

export function landmarkStateFromDoc(id: string, d: Record<string, unknown>): LandmarkState {
  const tier = parseTier(d.tier);
  return {
    id,
    name: str(d.name) ?? "?",
    lat: num(d.lat) ?? 0,
    lng: num(d.lng) ?? 0,
    tier,
    radiusM: num(d.radiusM) ?? radiusMeters(tier),
    ownerUid: str(d.ownerUid),
    ownerClanId: str(d.ownerClanId),
    protectedUntil: num(d.protectedUntil),
    incomeSince: num(d.incomeSince),
    tower: towerFromDoc(d.tower),
    siege: siegeFromDoc(d.siege),
    siegeNotifiedAt: num(d.siegeNotifiedAt),
  };
}
