/**
 * Puan yazımı (DESIGN §12). Puanları YALNIZCA sunucu yazar.
 *
 * users/{uid}:  score (toplam), weeklyScore, scoreWeek
 * clans/{id}:   weeklyScore, scoreWeek  (üyelerin haftalık toplamı)
 *
 * Sık yol: aynı haftaysa `increment` (transaction yok, çakışma yok).
 * Haftanın ilk puanında haftalık sayaç transaction ile sıfırlanır.
 */
import { DocumentReference, FieldValue } from "firebase-admin/firestore";
import { logger } from "firebase-functions";
import { db } from "./admin";
import { defenseLandmarkCooldownMs, utcDay } from "./rules";
import type { DefenseAward } from "./siege";
import { isoWeekKey } from "./week";

/** Saf: bir belgeye `points` eklenince yeni haftalık değerler. */
export function nextWeekly(
  current: { weeklyScore?: unknown; scoreWeek?: unknown },
  points: number,
  week: string,
): { weeklyScore: number; scoreWeek: string } {
  const same = current.scoreWeek === week;
  const prev = same && typeof current.weeklyScore === "number" ? current.weeklyScore : 0;
  return { weeklyScore: prev + points, scoreWeek: week };
}

async function addWeekly(ref: DocumentReference, points: number, week: string, extra: Record<string, unknown> = {}) {
  const snap = await ref.get();
  if (!snap.exists) return null;
  if (snap.get("scoreWeek") === week) {
    await ref.update({ weeklyScore: FieldValue.increment(points), ...extra });
    return snap;
  }
  await db().runTransaction(async (tx) => {
    const fresh = await tx.get(ref);
    tx.update(ref, { ...nextWeekly(fresh.data() ?? {}, points, week), ...extra });
  });
  return snap;
}

/** Oyuncuya (ve klanına) puan ekler. Asla fırlatmaz; hata loglanır. */
export async function addScore(uid: string, points: number, now = Date.now()): Promise<void> {
  if (!(points > 0)) return;
  const week = isoWeekKey(new Date(now));
  try {
    const user = await addWeekly(db().doc(`users/${uid}`), points, week, {
      score: FieldValue.increment(points),
    });
    const clanId = user?.get("clanId");
    if (typeof clanId === "string" && clanId) {
      await addWeekly(db().doc(`clans/${clanId}`), points, week);
    }
  } catch (err) {
    logger.error("Puan yazılamadı", { uid, points, err: String(err) });
  }
}

/** Saf: savunma ödülünün hile önleme anahtarları. */
export function defenseKeys(a: DefenseAward, now: number): { pair: string; cooldown: string } {
  return {
    pair: `${a.attackerUid}_${a.defenderUid}_${utcDay(now)}`,
    cooldown: `${a.landmarkId}_${a.defenderUid}`,
  };
}

/**
 * Savunma puanı (DESIGN §12): aynı saldıran–savunmacı ikilisi günde 1 kez,
 * aynı yapıdan aynı savunmacıya 6 saatte 1 kez. Verildiyse true.
 */
export async function awardDefense(a: DefenseAward, now = Date.now()): Promise<boolean> {
  if (a.points <= 0 || a.attackerUid === a.defenderUid) return false;
  const fs = db();
  const k = defenseKeys(a, now);
  const pairRef = fs.doc(`defensePairs/${k.pair}`);
  const cdRef = fs.doc(`defenseCooldowns/${k.cooldown}`);
  try {
    const ok = await fs.runTransaction(async (tx) => {
      const [pair, cd] = await tx.getAll(pairRef, cdRef);
      if (pair.exists) return false;
      const last = cd.get("at");
      if (typeof last === "number" && now - last < defenseLandmarkCooldownMs) return false;
      tx.set(pairRef, { at: now, landmarkId: a.landmarkId });
      tx.set(cdRef, { at: now });
      return true;
    });
    if (ok) await addScore(a.defenderUid, a.points, now);
    return ok;
  } catch (err) {
    logger.error("Savunma puanı verilemedi", { ...a, err: String(err) });
    return false;
  }
}
