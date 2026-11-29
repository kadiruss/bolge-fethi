/** Oyun callable'ları: kuşatma, kule, gelir, koşu ödülü, yapı içe aktarma. */
import { DocumentData, FieldValue } from "firebase-admin/firestore";
import { HttpsError } from "firebase-functions/v2/https";
import { logger } from "firebase-functions";
import { authedCall, db, requireId, requireLatLng } from "./admin";
import { RuleError, computeCollection, evaluateRunReward, planTower } from "./economy";
import { buildOverpassQuery, fetchOverpass, parseOverpass } from "./overpass";
import { legendary, legendaryDoc } from "./legendary";
import { writeLegendary } from "./seed";
import {
  FlagSpec,
  captureRequirement,
  haversineMeters,
  parseTier,
  presenceTimeoutMs,
  tileBounds,
  tileKey as tileKeyOf,
} from "./rules";
import { LastPos, PlayerState, applyPing, defenseAwards, landmarkStateFromDoc, siegeFromDoc } from "./siege";
import { sendSiegeEvents } from "./notify";
import { addScore, awardDefense } from "./score";
import { holdPoints, runPoints, siegeAbandonAfterMs } from "./rules";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { capCellPoints, maxSamplesPerChunk, processPath, stateFromDoc } from "./path";
import { cellNewPoints, cellStealPoints, cellRegion, latStep, lngStep } from "./rules";

const TILE_TTL_MS = 30 * 24 * 3_600_000;
const TILE_LOCK_MS = 90_000;
const MAX_COLLECT = 450;

const str = (v: unknown) => (typeof v === "string" ? v : null);
const int = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : 0);

function lastPosOf(d: DocumentData | undefined): LastPos | null {
  const p = d?.lastPos;
  return p && typeof p.lat === "number" && typeof p.lng === "number" && typeof p.at === "number"
    ? { lat: p.lat, lng: p.lng, at: p.at }
    : null;
}

// ---------------------------------------------------------------------------
// siegePing {landmarkId, lat, lng, accuracy} → SiegeStatus
// ---------------------------------------------------------------------------
export const siegePing = authedCall(async (uid, data) => {
  const landmarkId = requireId(data.landmarkId, "Yapı");
  const { lat, lng } = requireLatLng(data.lat, data.lng);
  const accuracy = typeof data.accuracy === "number" && Number.isFinite(data.accuracy) ? data.accuracy : 30;
  const fs = db();
  const lmRef = fs.doc(`landmarks/${landmarkId}`);
  const userRef = fs.doc(`users/${uid}`);
  // Gizlilik: son konum herkese açık users belgesinde DEĞİL, sunucuya özel belgede.
  const privRef = fs.doc(`userPrivate/${uid}`);

  const result = await fs.runTransaction(async (tx) => {
    const [lmSnap, userSnap, privSnap] = await tx.getAll(lmRef, userRef, privRef);
    if (!lmSnap.exists) throw new RuleError("not-found", "Yapı bulunamadı.");
    const now = Date.now();
    const landmark = landmarkStateFromDoc(landmarkId, lmSnap.data()!);
    const u = userSnap.data() ?? {};
    const clanId = str(u.clanId);

    let clanFlag: FlagSpec | null = null;
    if (clanId) {
      const clanSnap = await tx.get(fs.doc(`clans/${clanId}`));
      clanFlag = (clanSnap.get("flag") as FlagSpec | undefined) ?? null;
    }
    // Gereken ≥ 2 ise diğer aktif katılımcıların klanları gerekir.
    const clanOf: Record<string, string | null> = {};
    if (landmark.siege && captureRequirement(landmark, now).attackers >= 2) {
      const others = Object.entries(landmark.siege.participants)
        .filter(([p, t]) => p !== uid && now - t <= presenceTimeoutMs)
        .map(([p]) => fs.doc(`users/${p}`));
      if (others.length) {
        for (const s of await tx.getAll(...others)) clanOf[s.id] = str(s.get("clanId"));
      }
    }

    const player: PlayerState = {
      uid,
      name: str(u.name) ?? "Fatih",
      clanId,
      clanTag: str(u.clanTag),
      flag: (u.flag as FlagSpec | undefined) ?? null,
      clanFlag,
      photoUrl: str(u.photoUrl),
      photoHidden: u.photoHidden === true,
      lastPos: lastPosOf(privSnap.data()),
      vehicleCooldownUntil:
        typeof privSnap.get("vehicleCooldownUntil") === "number"
          ? (privSnap.get("vehicleCooldownUntil") as number)
          : null,
    };
    const r = applyPing(landmark, { lat, lng, accuracy }, player, now, clanOf);

    // update(): üst düzey alanları (siege haritası dahil) tamamen değiştirir.
    if (r.landmarkUpdate) tx.update(lmRef, r.landmarkUpdate);
    for (const p of r.playerUpdates) {
      if (p.lastPos) tx.set(fs.doc(`userPrivate/${p.uid}`), { lastPos: p.lastPos }, { merge: true });
      if (p.vehicleCooldownUntil) {
        tx.set(fs.doc(`userPrivate/${p.uid}`), { vehicleCooldownUntil: p.vehicleCooldownUntil }, { merge: true });
      }
      if (p.coinsDelta) {
        tx.set(fs.doc(`users/${p.uid}`), { coins: FieldValue.increment(p.coinsDelta) }, { merge: true });
      }
    }
    return { ...r, landmark, now };
  });

  if (result.events.length) await sendSiegeEvents(result.events);
  // DESIGN §12: puanlar transaction dışında (sık yol çakışmasız increment).
  for (const s of result.scores ?? []) await addScore(s.uid, s.points, result.now);
  if (result.abandoned) {
    for (const a of defenseAwards(result.landmark, result.abandoned)) await awardDefense(a, result.now);
  }
  return result.status;
});

// ---------------------------------------------------------------------------
// buildTower {landmarkId} → {coins}
// ---------------------------------------------------------------------------
export const buildTower = authedCall(async (uid, data) => {
  const landmarkId = requireId(data.landmarkId, "Yapı");
  const fs = db();
  return fs.runTransaction(async (tx) => {
    const lmRef = fs.doc(`landmarks/${landmarkId}`);
    const userRef = fs.doc(`users/${uid}`);
    const [lmSnap, userSnap] = await tx.getAll(lmRef, userRef);
    if (!lmSnap.exists) throw new RuleError("not-found", "Yapı bulunamadı.");
    const standing = await tx.get(fs.collection("landmarks").where("tower.builderUid", "==", uid));
    const l = landmarkStateFromDoc(landmarkId, lmSnap.data()!);
    const coins = int(userSnap.get("coins"));
    const tower = planTower(
      { ownerUid: l.ownerUid, tier: l.tier, tower: l.tower },
      { uid, coins, isPro: userSnap.get("isPro") === true },
      standing.size,
      Date.now(),
    );
    tx.update(lmRef, { tower });
    tx.set(userRef, { coins: FieldValue.increment(-tower.cost) }, { merge: true });
    return { coins: coins - tower.cost };
  });
});

// ---------------------------------------------------------------------------
// collectIncome {} → {collected, coins}
// ---------------------------------------------------------------------------
export const collectIncome = authedCall(async (uid) => {
  const fs = db();
  return fs.runTransaction(async (tx) => {
    const userRef = fs.doc(`users/${uid}`);
    const userSnap = await tx.get(userRef);
    const owned = await tx.get(fs.collection("landmarks").where("ownerUid", "==", uid).limit(MAX_COLLECT));
    const now = Date.now();
    const sources = owned.docs.map((d) => ({
      id: d.id,
      tier: parseTier(d.get("tier")),
      incomeSince: typeof d.get("incomeSince") === "number" ? (d.get("incomeSince") as number) : null,
    }));
    const { collected } = computeCollection(sources, userSnap.get("isPro") === true, now);
    const hold = sources.reduce(
      (sum, l) => sum + (l.incomeSince == null ? 0 : holdPoints(l.tier, now - l.incomeSince)),
      0,
    );
    for (const d of owned.docs) tx.update(d.ref, { incomeSince: now });
    if (collected > 0) tx.set(userRef, { coins: FieldValue.increment(collected) }, { merge: true });
    return { collected, coins: int(userSnap.get("coins")) + collected, hold, now };
  }).then(async (r) => {
    await addScore(uid, r.hold, r.now);
    return { collected: r.collected, coins: r.coins };
  });
});

// ---------------------------------------------------------------------------
// claimRunReward {runId} → {reward, coins}
// ---------------------------------------------------------------------------
export const claimRunReward = authedCall(async (uid, data) => {
  const runId = requireId(data.runId, "Koşu");
  const fs = db();
  return fs.runTransaction(async (tx) => {
    const runRef = fs.doc(`users/${uid}/runs/${runId}`);
    const userRef = fs.doc(`users/${uid}`);
    const [runSnap, userSnap] = await tx.getAll(runRef, userRef);
    if (!runSnap.exists) throw new RuleError("not-found", "Koşu bulunamadı.");
    const now = Date.now();
    const r = evaluateRunReward(
      runSnap.data()!,
      { runRewardDay: str(userSnap.get("runRewardDay")), runRewardToday: int(userSnap.get("runRewardToday")) },
      now,
    );
    tx.update(runRef, { rewardClaimed: true, reward: r.reward, rewardClaimedAt: now });
    tx.set(
      userRef,
      { coins: FieldValue.increment(r.reward), runRewardDay: r.day, runRewardToday: r.today },
      { merge: true },
    );
    return { reward: r.reward, coins: int(userSnap.get("coins")) + r.reward, points: r.points, now };
  }).then(async (r) => {
    await addScore(uid, r.points, r.now);
    return { reward: r.reward, coins: r.coins, points: r.points };
  });
});

// ---------------------------------------------------------------------------
// submitRunPath {runId, samples:[{lat,lng,t,acc,gap?}]} → {newCells, capturedCells, points, vehicleCooldownUntil}
// DESIGN §14: hücreleri yalnızca sunucu yazar; rota burada doğrulanır.
// ---------------------------------------------------------------------------
export const submitRunPath = authedCall(async (uid, data) => {
  const runId = requireId(data.runId, "Koşu");
  const samples = Array.isArray(data.samples) ? (data.samples as unknown[]) : null;
  if (!samples || samples.length > maxSamplesPerChunk) {
    throw new HttpsError("invalid-argument", `En fazla ${maxSamplesPerChunk} nokta gönderilebilir.`);
  }
  const fs = db();
  const userRef = fs.doc(`users/${uid}`);
  const privRef = fs.doc(`userPrivate/${uid}`);

  const out = await fs.runTransaction(async (tx) => {
    const [userSnap, privSnap] = await tx.getAll(userRef, privRef);
    if (!userSnap.exists) throw new RuleError("failed-precondition", "Önce profil oluştur.");
    const now = Date.now();
    const prev = stateFromDoc(privSnap.get("runPath"));
    // Araç soğuması kuşatmayla ortak (siegePing de aynı alanı yazar).
    const sharedCool = typeof privSnap.get("vehicleCooldownUntil") === "number"
      ? (privSnap.get("vehicleCooldownUntil") as number)
      : null;
    const seed = prev ? { ...prev, cooldownUntil: Math.max(prev.cooldownUntil ?? 0, sharedCool ?? 0) || null } : null;
    const r = processPath(
      seed ?? (sharedCool ? { runId: "", last: null, window: [], cooldownUntil: sharedCool, day: "", dayCellPoints: 0 } : null),
      runId,
      samples,
      now,
    );

    const refs = r.cells.map((id) => fs.doc(`cells/${id}`));
    const snaps = refs.length ? await tx.getAll(...refs) : [];
    const name = str(userSnap.get("name")) ?? "Fatih";
    const color = int(userSnap.get("color"));
    let newCells = 0;
    let capturedCells = 0;
    snaps.forEach((snap, i) => {
      const owner = snap.get("ownerId");
      if (owner === uid) return;
      if (owner) capturedCells++;
      else newCells++;
      const [row, col] = r.cells[i].split(":").map(Number);
      tx.set(refs[i], {
        ownerId: uid,
        ownerName: name,
        color,
        capturedAt: now,
        region: cellRegion((row + 0.5) * latStep, (col + 0.5) * lngStep),
      });
    });
    const earned = newCells * cellNewPoints + capturedCells * cellStealPoints;
    const capped = capCellPoints(r.state, earned);
    const cool = capped.state.cooldownUntil;
    tx.set(
      privRef,
      { runPath: capped.state, ...(cool && cool > (sharedCool ?? 0) ? { vehicleCooldownUntil: cool } : {}) },
      { merge: true },
    );
    return {
      newCells,
      capturedCells,
      points: capped.points,
      vehicleCooldownUntil: cool && cool > now ? cool : null,
      rejected: r.rejected,
      now,
    };
  });
  await addScore(uid, out.points, out.now);
  return {
    newCells: out.newCells,
    capturedCells: out.capturedCells,
    points: out.points,
    vehicleCooldownUntil: out.vehicleCooldownUntil,
    rejected: out.rejected,
  };
});

// ---------------------------------------------------------------------------
// sweepSieges: terk edilmiş kuşatmaları kapatır, savunma puanlarını dağıtır (§12).
// ---------------------------------------------------------------------------
export const sweepSieges = onSchedule("every 10 minutes", async () => {
  const fs = db();
  const now = Date.now();
  const stale = await fs
    .collection("landmarks")
    .where("siege.lastTickAt", "<", now - siegeAbandonAfterMs)
    .limit(200)
    .get();
  for (const d of stale.docs) {
    try {
      const closed = await fs.runTransaction(async (tx) => {
        const snap = await tx.get(d.ref);
        const data = snap.data();
        const siege = data ? siegeFromDoc(data.siege) : null;
        if (!data || !siege || now - siege.lastTickAt <= siegeAbandonAfterMs) return null;
        tx.update(d.ref, { siege: null });
        return { landmark: landmarkStateFromDoc(d.id, data), siege };
      });
      if (closed) {
        for (const a of defenseAwards(closed.landmark, closed.siege)) await awardDefense(a, now);
      }
    } catch (err) {
      logger.error("Kuşatma kapatılamadı", { id: d.id, err: String(err) });
    }
  }
  logger.info("sweepSieges", { closed: stale.size });
});

// ---------------------------------------------------------------------------
// landmarksInArea {lat, lng} → {imported}
// ---------------------------------------------------------------------------
export const landmarksInArea = authedCall(async (_uid, data) => {
  const { lat, lng } = requireLatLng(data.lat, data.lng);
  const key = tileKeyOf(lat, lng);
  const fs = db();
  const tileRef = fs.doc(`landmarkTiles/${key}`);

  // Önbellek + eşzamanlı içe aktarma kilidi.
  const go = await fs.runTransaction(async (tx) => {
    const t = (await tx.get(tileRef)).data();
    const now = Date.now();
    if (typeof t?.importedAt === "number" && now - t.importedAt < TILE_TTL_MS) return false;
    if (typeof t?.fetchingAt === "number" && now - t.fetchingAt < TILE_LOCK_MS) return false;
    tx.set(tileRef, { fetchingAt: now }, { merge: true });
    return true;
  });
  if (!go) return { imported: 0 };

  let json: unknown;
  try {
    json = await fetchOverpass(buildOverpassQuery(key));
  } catch (e) {
    logger.warn("Overpass hatası", { key, err: String(e) });
    await tileRef.set({ fetchingAt: FieldValue.delete() }, { merge: true });
    throw new HttpsError("unavailable", "Harita verisi şu an alınamadı, sonra tekrar dene.");
  }

  const [s, w, n, e] = tileBounds(key);
  const cLat = (s + n) / 2;
  const cLng = (w + e) / 2;
  // 300 m tekilleştirmesi için karo çevresindeki efsanevi yapılar (~5 km + pay).
  const nearLegendary = legendary.filter((l) => haversineMeters(cLat, cLng, l.lat, l.lng) < 10_000);
  const inTile = nearLegendary.filter((l) => tileKeyOf(l.lat, l.lng) === key).map(legendaryDoc);
  const items = [
    ...inTile.map((d) => ({ id: d.id, data: d.data })),
    ...parseOverpass(json, nearLegendary).map((o) => ({ id: o.id, data: o.data })),
  ];

  const refs = items.map((i) => fs.doc(`landmarks/${i.id}`));
  const existing = refs.length ? await fs.getAll(...refs) : [];
  const batch = fs.batch();
  let imported = 0;
  items.forEach((it, i) => {
    if (!existing[i].exists) imported++;
    // merge: yalnızca statik alanlar yazılır; sahiplik/kule/kuşatma korunur.
    batch.set(refs[i], it.data, { merge: true });
  });
  batch.set(tileRef, { importedAt: Date.now(), count: items.length, fetchingAt: FieldValue.delete() }, { merge: true });
  await batch.commit();
  return { imported };
});

// ---------------------------------------------------------------------------
// seedLegendary {} → {count}   (yalnızca `admin` özel claim'i olanlar)
// ---------------------------------------------------------------------------
export const seedLegendary = authedCall(async (_uid, _data, req) => {
  if (req.auth?.token?.admin !== true) {
    throw new RuleError("permission-denied", "Yalnızca yönetici.");
  }
  return { count: await writeLegendary(db()) };
});
