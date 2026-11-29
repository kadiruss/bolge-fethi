import { test } from "node:test";
import assert from "node:assert/strict";
import { applyPing, landmarkStateFromDoc, LandmarkState, PingResult, PlayerState, SiegeDoc } from "./siege";
import { HOUR, MINUTE } from "./rules";

const T0 = Date.UTC(2026, 10, 28, 12, 0, 0);
const S = 1000;
const LAT = 29.9792;
const LNG = 31.1342;

function lm(extra: Partial<LandmarkState> = {}): LandmarkState {
  return { id: "cur_giza", name: "Giza", lat: LAT, lng: LNG, tier: "legendary", radiusM: 150, ...extra };
}
function pl(uid: string, extra: Partial<PlayerState> = {}): PlayerState {
  return { uid, name: uid.toUpperCase(), ...extra };
}
const here = { lat: LAT, lng: LNG, accuracy: 5 };
/** [meters] kuzeyde bir nokta. */
const north = (meters: number, accuracy = 5) => ({ lat: LAT + meters / 111195, lng: LNG, accuracy });

/** Sonucu landmark'a merge eder (Firestore set merge gibi). */
function merge(l: LandmarkState, r: PingResult): LandmarkState {
  return r.landmarkUpdate ? ({ ...l, ...r.landmarkUpdate } as LandmarkState) : l;
}

/** Sıralı ping senaryosu. */
class World {
  constructor(
    public l: LandmarkState,
    public players: Record<string, PlayerState> = {},
  ) {}
  last!: PingResult;
  ping(uid: string, at: number, p = here): PingResult {
    const player = this.players[uid] ?? pl(uid);
    const clanOf = Object.fromEntries(Object.values(this.players).map((x) => [x.uid, x.clanId ?? null]));
    const r = applyPing(this.l, p, player, at, clanOf);
    this.l = merge(this.l, r);
    for (const u of r.playerUpdates) {
      if (u.uid === uid && u.lastPos) this.players[uid] = { ...player, lastPos: u.lastPos };
    }
    this.last = r;
    return r;
  }
}

test("sahipsiz yapı tek kişiyle 2 dakikada ele geçirilir", () => {
  const w = new World(lm());
  assert.equal(w.ping("a", T0).status.state, "capturing");
  assert.equal(w.ping("a", T0 + 30 * S).status.progressSec, 30);
  assert.equal(w.ping("a", T0 + 60 * S).status.progressSec, 60);
  const r90 = w.ping("a", T0 + 90 * S);
  assert.equal(r90.status.state, "capturing");
  assert.deepEqual(r90.status, {
    state: "capturing",
    activeAttackers: 1,
    requiredAttackers: 1,
    progressSec: 90,
    requiredSec: 120,
  });
  const r = w.ping("a", T0 + 120 * S);
  assert.equal(r.status.state, "captured");
  assert.equal(r.events.length, 0, "sahipsiz yapıda bildirim yok");
  assert.equal(w.l.ownerUid, "a");
  assert.equal(w.l.siege, null);
  assert.equal((w.l as any).incomeSince, T0 + 120 * S);
  assert.equal(w.l.protectedUntil, T0 + 120 * S + 15 * MINUTE);
});

test("kendi yapın: ownLandmark, koruma süresi: protected", () => {
  const w = new World(lm({ ownerUid: "a", protectedUntil: T0 + 10 * MINUTE }));
  assert.equal(w.ping("a", T0).status.state, "ownLandmark");
  assert.equal(w.ping("b", T0).status.state, "protected");
  assert.equal(w.ping("b", T0 + 11 * MINUTE).status.state, "capturing");
});

test("klan arkadaşının yapısı ownLandmark", () => {
  const w = new World(lm({ ownerUid: "o", ownerClanId: "K" }), { m: pl("m", { clanId: "K" }) });
  const r = w.ping("m", T0);
  assert.equal(r.status.state, "ownLandmark");
  assert.equal(r.landmarkUpdate, null);
});

test("kuşatma başlayınca sahibe bildirim (30 dk'da bir)", () => {
  const w = new World(lm({ ownerUid: "o" }));
  const r = w.ping("a", T0);
  assert.equal(r.events.length, 1);
  assert.equal(r.events[0].type, "siegeStarted");
  assert.equal(r.events[0].ownerUid, "o");
  assert.equal(w.l.siegeNotifiedAt, T0);
  // terk → 11 dk sonra yeni kuşatma: 30 dk dolmadı, bildirim yok
  const r2 = w.ping("a", T0 + 11 * MINUTE);
  assert.equal(r2.status.progressSec, 0);
  assert.equal(r2.events.length, 0);
  const r3 = w.ping("a", T0 + 45 * MINUTE);
  assert.equal(r3.events.length, 1);
});

test("10 dk ping gelmezse kuşatma sıfırlanır", () => {
  const w = new World(lm());
  w.ping("a", T0);
  w.ping("a", T0 + 30 * S);
  w.ping("a", T0 + 60 * S);
  assert.equal(w.l.siege!.progressSec, 60);
  const r = w.ping("a", T0 + 60 * S + 10 * MINUTE + 1);
  assert.equal(r.status.progressSec, 0);
  assert.equal(w.l.siege!.startedAt, T0 + 60 * S + 10 * MINUTE + 1);
});

test("terk edilmiş kuşatma sahibin ping'iyle silinir", () => {
  const old: SiegeDoc = {
    attackerUid: "a", attackerClanId: null, startedAt: T0, lastTickAt: T0,
    progressSec: 50, participants: { a: T0 }, defenders: {},
  };
  const w = new World(lm({ ownerUid: "o", siege: old }));
  const r = w.ping("o", T0 + 11 * MINUTE);
  assert.equal(r.status.state, "ownLandmark");
  assert.deepEqual(r.landmarkUpdate, { siege: null });
});

test("bağlantı boşluğu bedava ilerleme vermez (en fazla 45 sn)", () => {
  const w = new World(lm());
  w.ping("a", T0);
  assert.equal(w.ping("a", T0 + 85 * S).status.progressSec, 45);
  // 5 dk boşluk: yine en fazla 45 sn
  assert.equal(w.ping("a", T0 + 385 * S).status.progressSec, 90);
});

test("savunmacı varken sayaç durur (contested), gidince devam eder", () => {
  const w = new World(lm({ ownerUid: "o" }), { d: pl("d", { clanId: "K" }), o: pl("o", { clanId: "K" }) });
  w.l.ownerClanId = "K";
  w.ping("a", T0);
  assert.equal(w.ping("a", T0 + 30 * S).status.progressSec, 30);
  const dr = w.ping("d", T0 + 40 * S); // sahibin klanından savunmacı
  assert.equal(dr.status.state, "ownLandmark");
  assert.equal(dr.status.activeAttackers, 1);
  assert.equal(w.l.siege!.defenders.d, T0 + 40 * S);
  const r = w.ping("a", T0 + 60 * S);
  assert.equal(r.status.state, "contested");
  assert.equal(r.status.progressSec, 30);
  assert.equal(w.ping("a", T0 + 90 * S).status.state, "contested");
  // savunmacı 90 sn'den uzun süredir ping atmadı → devam
  const r2 = w.ping("a", T0 + 131 * S);
  assert.equal(r2.status.state, "capturing");
  assert.equal(r2.status.progressSec, 30 + 41);
});

test("sahip kuşatmayı durdurabilir ve sahipli kulesiz yapı 3 dk", () => {
  const w = new World(lm({ ownerUid: "o" }));
  for (let t = 0; t <= 150; t += 30) w.ping("a", T0 + t * S);
  assert.equal(w.l.siege!.progressSec, 150);
  w.ping("o", T0 + 160 * S);
  assert.equal(w.ping("a", T0 + 180 * S).status.state, "contested");
  // o: 100 sn önce → pasif; 150 + min(80, 45) = 195 ≥ 180
  const r = w.ping("a", T0 + 260 * S);
  assert.equal(r.status.state, "captured");
  assert.equal(r.status.requiredSec, 180);
  assert.equal(r.events.at(-1)!.type, "captured");
  assert.equal(r.events.at(-1)!.ownerUid, "o");
});

test("L7 kule: aynı klandan 2 saldıran gerekir; iade kurana", () => {
  const tower = { builderUid: "o", builtAt: T0 - 6 * HOUR, cost: 1000 };
  const flagK = { pattern: "cross", colors: [1, 2, 3], emblem: "lion" };
  const w = new World(lm({ ownerUid: "o", tower }), {
    a1: pl("a1", { clanId: "X", clanTag: "XX", clanFlag: flagK, flag: { pattern: "solid", colors: [9, 9, 9], emblem: "none" } }),
    a2: pl("a2", { clanId: "X" }),
    y: pl("y", { clanId: "Y" }),
    n: pl("n"),
  });
  const r1 = w.ping("a1", T0);
  assert.equal(r1.status.state, "waitingForMembers");
  assert.equal(r1.status.requiredAttackers, 2);
  assert.equal(r1.status.requiredSec, 35 * 60);
  // başka klan ve klansız oyuncu sayılmaz
  assert.equal(w.ping("y", T0 + 5 * S).status.state, "contested");
  w.ping("n", T0 + 6 * S);
  assert.equal(w.ping("a1", T0 + 30 * S).status.state, "waitingForMembers");
  assert.equal(w.l.siege!.progressSec, 0);
  assert.equal(w.ping("a2", T0 + 31 * S).status.state, "capturing");
  let t = 31;
  let r!: PingResult;
  while (t < 60 * 60) {
    t += 30;
    r = w.ping("a1", T0 + t * S);
    if (r.status.state === "captured") break;
    r = w.ping("a2", T0 + t * S);
    if (r.status.state === "captured") break;
  }
  assert.equal(r.status.state, "captured");
  assert.ok(r.status.progressSec >= 35 * 60);
  // her turda ilk ping atan a1 ilerletir; tamamlayan son ping a1'in
  assert.equal(w.l.ownerUid, "a1");
  assert.equal((w.l as any).ownerClanId, "X");
  assert.equal((w.l as any).ownerClanTag, "XX");
  assert.deepEqual((w.l as any).ownerFlag, flagK, "klan bayrağı");
  assert.equal(w.l.tower, null);
  const refund = r.playerUpdates.find((u) => u.uid === "o");
  assert.deepEqual(refund, { uid: "o", coinsDelta: 500 });
});

test("kuşatan klan gidince başka klan devralır", () => {
  const tower = { builderUid: "o", builtAt: T0 - 6 * HOUR, cost: 200 };
  const w = new World(lm({ ownerUid: "o", tower }), {
    x: pl("x", { clanId: "X" }),
    y: pl("y", { clanId: "Y" }),
  });
  w.ping("x", T0);
  const r = w.ping("y", T0 + 100 * S); // x artık aktif değil
  assert.equal(r.status.state, "waitingForMembers");
  assert.equal(w.l.siege!.attackerClanId, "Y");
  assert.equal(w.l.siege!.attackerUid, "y");
});

test("menzil: yarıçap + min(doğruluk, 30)", () => {
  assert.equal(applyPing(lm(), north(200, 10), pl("a"), T0).status.state, "tooFar");
  assert.equal(applyPing(lm(), north(170, 25), pl("a"), T0).status.state, "capturing");
  assert.equal(applyPing(lm(), north(185, 100), pl("a"), T0).status.state, "tooFar");
  assert.equal(applyPing(lm(), north(178, 100), pl("a"), T0).status.state, "capturing");
  // tooFar yine de son konumu günceller
  const r = applyPing(lm(), north(500), pl("a"), T0);
  assert.equal(r.playerUpdates[0].lastPos!.at, T0);
  assert.equal(r.landmarkUpdate, null);
});

test("hız: son konumdan beri > 30 km/s ise tooFast", () => {
  const far = { lat: LAT + 1000 / 111195, lng: LNG, at: T0 - 30 * S }; // 1 km / 30 sn = 120 km/s
  const r = applyPing(lm(), here, pl("a", { lastPos: far }), T0);
  assert.equal(r.status.state, "tooFast");
  // DESIGN §13: tooFast son konumu GÜNCELLEMEZ ama 10 dk araç soğuması yazar.
  assert.deepEqual(r.playerUpdates, [{ uid: "a", vehicleCooldownUntil: T0 + 10 * MINUTE }]);
  assert.equal(r.landmarkUpdate, null);
  // 200 m / 30 sn = 24 km/s → kabul
  const near = { lat: LAT + 200 / 111195, lng: LNG, at: T0 - 30 * S };
  assert.equal(applyPing(lm(), here, pl("a", { lastPos: near }), T0).status.state, "capturing");
  // 30 dk'dan eski konum dikkate alınmaz
  const old = { lat: 41, lng: 29, at: T0 - 31 * MINUTE };
  assert.equal(applyPing(lm(), here, pl("a", { lastPos: old }), T0).status.state, "capturing");
  // aynı saniyede GPS titremesi (doğruluk payı içinde) reddedilmez
  const jitter = { lat: LAT + 8 / 111195, lng: LNG, at: T0 };
  assert.equal(applyPing(lm(), here, pl("a", { lastPos: jitter }), T0).status.state, "capturing");
});

test("ele geçirmede eski sahibe bildirim; kulesiz iade yok; foto gizliyse null", () => {
  const w = new World(lm({ ownerUid: "o" }), { a: pl("a", { photoUrl: "http://p", photoHidden: true }) });
  for (let t = 0; t <= 180; t += 30) w.ping("a", T0 + t * S);
  assert.equal(w.last.status.state, "captured");
  assert.equal((w.l as any).ownerPhotoUrl, null);
  assert.equal(w.last.playerUpdates.filter((u) => u.coinsDelta).length, 0);
  assert.deepEqual(
    w.last.events.map((e) => e.type),
    ["captured"],
  );
});

test("eski katılımcı kayıtları budanır", () => {
  const old: SiegeDoc = {
    attackerUid: "a", attackerClanId: null, startedAt: T0, lastTickAt: T0 + 9 * MINUTE,
    progressSec: 10, participants: { a: T0 + 9 * MINUTE, z: T0 }, defenders: { d: T0 },
  };
  const r = applyPing(lm({ ownerUid: "o", siege: old }), here, pl("a"), T0 + 11 * MINUTE);
  const s = r.landmarkUpdate!.siege as SiegeDoc;
  assert.deepEqual(Object.keys(s.participants).sort(), ["a"]);
  assert.deepEqual(s.defenders, {});
});

test("landmarkStateFromDoc Dart toMap biçimini okur", () => {
  const st = landmarkStateFromDoc("osm_node_1", {
    name: "Saat Kulesi", lat: 41, lng: 29, tier: "historic", region: "1:2", source: "osm",
    ownerUid: "o", ownerClanId: null, protectedUntil: null,
    tower: { builderUid: "o", builtAt: 5, cost: 200 },
    siege: { attackerUid: "a", attackerClanId: null, startedAt: 1, lastTickAt: 2, progressSec: 3,
      participants: { a: 2, bad: "x" }, defenders: {} },
  });
  assert.equal(st.radiusM, 100, "radiusM yoksa tier'dan");
  assert.deepEqual(st.tower, { builderUid: "o", builtAt: 5, cost: 200 });
  assert.deepEqual(st.siege!.participants, { a: 2 });
  assert.equal(landmarkStateFromDoc("x", { tier: "zzz", tower: { cost: 1 } }).tower, null);
});


// --- DESIGN §13 araç soğuması ------------------------------------------------
test("araç soğuması: süre dolana kadar ping'ler reddedilir", () => {
  const cooling = pl("a", { vehicleCooldownUntil: T0 + 5 * MINUTE });
  const r = applyPing(lm(), here, cooling, T0);
  assert.equal(r.status.state, "vehicleCooldown");
  assert.equal(r.landmarkUpdate, null);
  assert.equal(r.playerUpdates.length, 0);
  // Süre dolunca normal
  assert.equal(applyPing(lm(), here, cooling, T0 + 5 * MINUTE).status.state, "capturing");
});

// --- DESIGN §12 puan ---------------------------------------------------------
import { defenseAwards } from "./siege";

test("ele geçirme: aktif her saldırana puan, eski sahibe elde tutma puanı", () => {
  // Sahipli, kulesiz yerel yapı (3 dk). Eski sahip 5 saattir tutuyor.
  const owned = lm({ tier: "local", radiusM: 60, ownerUid: "o", incomeSince: T0 - 5 * 60 * MINUTE });
  let r = applyPing(owned, here, pl("a"), T0);
  let l = { ...owned, siege: r.landmarkUpdate!.siege as never };
  for (let i = 1; i <= 6; i++) {
    r = applyPing(l, here, pl("a"), T0 + i * 30 * S);
    if (r.status.state === "captured") break;
    l = { ...l, siege: r.landmarkUpdate!.siege as never };
  }
  assert.equal(r.status.state, "captured");
  assert.deepEqual(r.scores, [
    { uid: "a", points: 13, reason: "capture" }, // 1 × (10 + 1×3)
    { uid: "o", points: 5, reason: "hold" }, // 5 sa × 1
  ]);
});

test("savunma: aktif süreler birikir, terk edilince savunmacı puan alır", () => {
  const owned = lm({ tier: "local", radiusM: 60, ownerUid: "o" });
  // Saldıran a başlatır, savunmacı o gelir; ikisi 30 sn arayla 3 dk boyunca ping atar.
  let r = applyPing(owned, here, pl("a"), T0);
  let l = { ...owned, siege: r.landmarkUpdate!.siege as never };
  for (let i = 1; i <= 6; i++) {
    const t = T0 + i * 30 * S;
    r = applyPing(l, here, pl("o"), t); // savunmacı
    l = { ...l, siege: r.landmarkUpdate!.siege as never };
    r = applyPing(l, here, pl("a"), t + 1000); // saldıran (sayaç durur: contested)
    assert.equal(r.status.state, "contested");
    l = { ...l, siege: r.landmarkUpdate!.siege as never };
  }
  const siege = l.siege as unknown as { attackerActiveSec: Record<string, number>; defenderActiveSec: Record<string, number> };
  assert.ok(siege.defenderActiveSec.o >= 150, `savunmacı süresi ${siege.defenderActiveSec.o}`);
  assert.ok(siege.attackerActiveSec.a >= 150);
  // Saldıran gider; 10 dk sonra başka bir ping kuşatmayı terk edilmiş bulur.
  const later = applyPing(l, here, pl("x"), T0 + 20 * MINUTE);
  assert.ok(later.abandoned, "terk edilen kuşatma raporlanmalı");
  const awards = defenseAwards(l, later.abandoned!);
  assert.deepEqual(awards, [{ landmarkId: l.id, defenderUid: "o", attackerUid: "a", points: 6 }]);
});

test("savunma: kısa (2 dk altı) saldırı puan vermez", () => {
  const owned = lm({ ownerUid: "o" });
  let r = applyPing(owned, here, pl("a"), T0);
  let l = { ...owned, siege: r.landmarkUpdate!.siege as never };
  r = applyPing(l, here, pl("o"), T0 + 30 * S);
  l = { ...l, siege: r.landmarkUpdate!.siege as never };
  r = applyPing(l, here, pl("o"), T0 + 60 * S);
  l = { ...l, siege: r.landmarkUpdate!.siege as never };
  assert.deepEqual(defenseAwards(l, l.siege as never), []);
});
