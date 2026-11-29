/**
 * Ekonominin saf kısımları (DESIGN §3, §5). Callable'lar `game.ts` içinde
 * transaction'a sarılır.
 */
import {
  LandmarkTier,
  TowerDoc,
  applyPro,
  haversineMeters,
  income,
  maxSpeedKmh,
  runReward,
  towerCost,
  towerLimit,
  utcDay,
  runPoints,
} from "./rules";

export type ErrorCode =
  | "invalid-argument"
  | "failed-precondition"
  | "not-found"
  | "already-exists"
  | "resource-exhausted"
  | "permission-denied"
  | "unavailable";

/** Kurallardan doğan, istemciye Türkçe mesajla dönen hata. */
export class RuleError extends Error {
  constructor(
    public code: ErrorCode,
    message: string,
  ) {
    super(message);
  }
}

// --- Gelir -----------------------------------------------------------------

export interface IncomeSource {
  id: string;
  tier: LandmarkTier;
  incomeSince?: number | null;
}

/** Her yapı için floor(saat·gelir) toplanır, toplamda Pro çarpanı uygulanır. */
export function computeCollection(
  owned: IncomeSource[],
  isPro: boolean,
  now: number,
): { collected: number; ids: string[] } {
  let total = 0;
  const ids: string[] = [];
  for (const l of owned) {
    ids.push(l.id);
    if (l.incomeSince == null) continue;
    total += income(l.tier, now - l.incomeSince);
  }
  return { collected: applyPro(total, isPro), ids };
}

// --- Kule ------------------------------------------------------------------

export interface TowerSite {
  ownerUid?: string | null;
  tier: LandmarkTier;
  tower?: TowerDoc | null;
}

/** Kule kurulabiliyor mu? Kurulabiliyorsa yeni kule belgesini döndürür. */
export function planTower(
  l: TowerSite,
  player: { uid: string; coins: number; isPro: boolean },
  standingTowers: number,
  now: number,
): TowerDoc {
  if (l.ownerUid !== player.uid) {
    throw new RuleError("failed-precondition", "Bu yapı senin değil.");
  }
  if (l.tower) throw new RuleError("already-exists", "Bu yapıda zaten bir kule var.");
  const limit = towerLimit(player.isPro);
  if (standingTowers >= limit) {
    throw new RuleError(
      "resource-exhausted",
      player.isPro
        ? `En fazla ${limit} kulen olabilir.`
        : `En fazla ${limit} kulen olabilir. Pro ile ${towerLimit(true)}.`,
    );
  }
  const cost = towerCost(l.tier);
  if (player.coins < cost) {
    throw new RuleError("failed-precondition", `Yetersiz altın: ${cost} gerekli.`);
  }
  return { builderUid: player.uid, builtAt: now, cost };
}

// --- Koşu ödülü -----------------------------------------------------------

export interface RunDoc {
  startedAt?: unknown;
  durationSec?: unknown;
  distanceMeters?: unknown;
  /** Düz liste [lat,lng,lat,lng...] */
  path?: unknown;
  rewardClaimed?: unknown;
}

export interface RewardUserState {
  runRewardDay?: string | null;
  runRewardToday?: number | null;
}

/** Düz [lat,lng,...] yolunun uzunluğu (m); yol yoksa null. */
export function pathLengthMeters(path: unknown): number | null {
  if (!Array.isArray(path) || path.length < 4) return null;
  let d = 0;
  for (let i = 2; i + 1 < path.length; i += 2) {
    const [a, b, c, e] = [path[i - 2], path[i - 1], path[i], path[i + 1]];
    if (![a, b, c, e].every((x) => typeof x === "number" && Number.isFinite(x))) return null;
    d += haversineMeters(a, b, c, e);
  }
  return d;
}

/**
 * Ödül hesabı. İstemci koşu belgesini kendisi yazdığı için mesafe, kayıtlı yol
 * varsa yolun uzunluğuyla sınırlanır (şişirilmiş distanceMeters'a karşı).
 */
export function evaluateRunReward(
  run: RunDoc,
  user: RewardUserState,
  now: number,
): { reward: number; day: string; today: number; points: number } {
  if (run.rewardClaimed === true) {
    throw new RuleError("already-exists", "Bu koşunun ödülü zaten alındı.");
  }
  const distance = typeof run.distanceMeters === "number" ? run.distanceMeters : NaN;
  const duration = typeof run.durationSec === "number" ? run.durationSec : NaN;
  if (!Number.isFinite(distance) || distance < 0 || !Number.isFinite(duration) || duration < 0) {
    throw new RuleError("invalid-argument", "Koşu kaydı geçersiz.");
  }
  if (typeof run.startedAt === "number" && run.startedAt > now + 10 * 60_000) {
    throw new RuleError("invalid-argument", "Koşu zamanı geçersiz.");
  }
  const pathLen = pathLengthMeters(run.path);
  const effective = pathLen == null ? distance : Math.min(distance, pathLen);

  const day = utcDay(now);
  const already = user.runRewardDay === day ? user.runRewardToday ?? 0 : 0;
  const avgKmh = duration > 0 ? (effective / duration) * 3.6 : effective > 0 ? Infinity : 0;
  const reward = avgKmh > maxSpeedKmh ? 0 : runReward(effective, already);
  // DESIGN §12: koşu puanı (km başına 5, günlük sınır yok).
  return { reward, day, today: already + reward, points: runPoints(effective, avgKmh) };
}
