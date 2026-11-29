/**
 * Oyun dengesi kuralları. `docs/DESIGN.md` §2-5 ve
 * `lib/core/economy/rules.dart` (GameRules) ile BİREBİR aynı olmalıdır.
 * Sunucu yetkilidir. Saf modül: firebase bağımlılığı yok.
 */

export type LandmarkTier = "local" | "historic" | "legendary";

export const MINUTE = 60_000;
export const HOUR = 3_600_000;

export const maxIncomeHours = 24;
export const proIncomeMultiplier = 1.25;
export const towerRefundRatio = 0.5;
export const freeTowerLimit = 3;
export const proTowerLimit = 6;
export const maxTowerLevel = 24;
export const runRewardPerKm = 10;
export const maxRunRewardPerDay = 100;
export const maxClanMembers = 30;

export const pingIntervalMs = 30_000;
export const presenceTimeoutMs = 90_000;
export const siegeAbandonAfterMs = 10 * MINUTE;
export const protectionAfterCaptureMs = 15 * MINUTE;
export const maxSpeedKmh = 30;
/** Kuşatma bildirimi en fazla bu sıklıkta (DESIGN §4). */
export const siegeNotifyThrottleMs = 30 * MINUTE;
/** GPS doğruluğunun menzile eklenebilecek en fazla payı (m). */
export const maxAccuracyBonusM = 30;

export function parseTier(s: unknown): LandmarkTier {
  return s === "historic" || s === "legendary" ? s : "local";
}

export function radiusMeters(t: LandmarkTier): number {
  return t === "legendary" ? 150 : t === "historic" ? 100 : 60;
}

export function incomePerHour(t: LandmarkTier): number {
  return t === "legendary" ? 100 : t === "historic" ? 20 : 5;
}

export function towerCost(t: LandmarkTier): number {
  return t === "legendary" ? 1000 : t === "historic" ? 200 : 50;
}

export function towerLimit(isPro: boolean): number {
  return isPro ? proTowerLimit : freeTowerLimit;
}

/** `min(24, 1 + floor(saatAyakta))`. [standingMs] milisaniye. */
export function towerLevel(standingMs: number): number {
  return Math.min(maxTowerLevel, 1 + Math.floor(Math.max(0, standingMs) / HOUR));
}

/** `1 + floor((L-1)/6)` → 1..4 */
export function requiredAttackers(level: number): number {
  return 1 + Math.floor((level - 1) / 6);
}

/** `min(60, 5·L)` dakika */
export function siegeMinutes(level: number): number {
  return Math.min(60, 5 * level);
}

export function towerRefund(cost: number): number {
  return Math.floor(cost * towerRefundRatio);
}

/** Bir yapının [elapsedMs] süre için (24 saat sınırlı) geliri. Pro çarpanı hariç. */
export function income(tier: LandmarkTier, elapsedMs: number): number {
  const hours = Math.min(maxIncomeHours, Math.max(0, elapsedMs) / HOUR);
  return Math.floor(hours * incomePerHour(tier));
}

export function applyPro(total: number, isPro: boolean): number {
  return isPro ? Math.floor(total * proIncomeMultiplier) : total;
}

/** Koşu ödülü: km başına 10, günlük en fazla 100. */
export function runReward(distanceMeters: number, alreadyToday: number): number {
  const raw = Math.floor((distanceMeters / 1000) * runRewardPerKm);
  return Math.max(0, Math.min(raw, maxRunRewardPerDay - alreadyToday));
}

export interface TowerDoc {
  builderUid: string;
  builtAt: number;
  cost: number;
}

export interface CaptureRequirement {
  attackers: number;
  durationSec: number;
}

/** DESIGN §4 tablosu. */
export function captureRequirement(
  l: { ownerUid?: string | null; tower?: TowerDoc | null },
  now: number,
): CaptureRequirement {
  if (!l.ownerUid) return { attackers: 1, durationSec: 120 };
  if (!l.tower) return { attackers: 1, durationSec: 180 };
  const level = towerLevel(now - l.tower.builtAt);
  return { attackers: requiredAttackers(level), durationSec: siegeMinutes(level) * 60 };
}

// ---------------------------------------------------------------------------
// Puan (DESIGN §12) ve araç soğuması (DESIGN §13)
// ---------------------------------------------------------------------------

export const vehicleCooldownMs = 10 * MINUTE;
export const cellNewPoints = 1;
export const cellStealPoints = 2;
export const runPointsPerKm = 5;
/** Savunma puanı için savunmacının ve saldırının asgari aktif süresi. */
export const minDefenseActiveSec = 120;
/** Aynı yapıdan aynı savunmacıya en fazla bu sıklıkta savunma puanı. */
export const defenseLandmarkCooldownMs = 6 * HOUR;

export function tierMultiplier(t: LandmarkTier): number {
  return t === "legendary" ? 10 : t === "historic" ? 3 : 1;
}

/** `tierÇarpanı × (10 + gerekenSaldıran × gerekenDakika)` */
export function capturePoints(t: LandmarkTier, req: CaptureRequirement): number {
  return tierMultiplier(t) * (10 + req.attackers * Math.round(req.durationSec / 60));
}

export function defensePoints(t: LandmarkTier, req: CaptureRequirement): number {
  return Math.floor(capturePoints(t, req) / 2);
}

export function holdPointsPerHour(t: LandmarkTier): number {
  return t === "legendary" ? 10 : t === "historic" ? 3 : 1;
}

/** Elde tutma puanı: gelir gibi en fazla 24 saat birikir. */
export function holdPoints(t: LandmarkTier, elapsedMs: number): number {
  const hours = Math.min(maxIncomeHours, Math.max(0, elapsedMs) / HOUR);
  return Math.floor(hours * holdPointsPerHour(t));
}

/** Koşu puanı: km başına 5, günlük sınır yok; ortalama > 30 km/s ise 0. */
export function runPoints(effectiveMeters: number, avgKmh: number): number {
  if (!(avgKmh <= maxSpeedKmh)) return 0;
  return Math.floor((Math.max(0, effectiveMeters) / 1000) * runPointsPerKm);
}

// ---------------------------------------------------------------------------
// Coğrafya (lib/core/geo/cell_grid.dart ile aynı)
// ---------------------------------------------------------------------------

export const latStep = 0.0004;
export const lngStep = 0.0005;
export const cellsPerRegion = 25;
export const tileStep = 0.05;

/** Dart `(a / b).floor()` ile aynı (negatiflerde aşağı yuvarlar). */
export function floorDiv(a: number, b: number): number {
  return Math.floor(a / b);
}

/** Dart `CellId.region` ile aynı bölge anahtarı. */
export function cellRegion(lat: number, lng: number): string {
  const row = Math.floor(lat / latStep);
  const col = Math.floor(lng / lngStep);
  return `${floorDiv(row, cellsPerRegion)}:${floorDiv(col, cellsPerRegion)}`;
}

/** `floor(lat/0.05):floor(lng/0.05)` (DESIGN §9). */
export function tileKey(lat: number, lng: number): string {
  return `${Math.floor(lat / tileStep)}:${Math.floor(lng / tileStep)}`;
}

/** Karonun sınırları: [güney, batı, kuzey, doğu]. */
export function tileBounds(key: string): [number, number, number, number] {
  const [r, c] = key.split(":").map(Number);
  const s = round6(r * tileStep);
  const w = round6(c * tileStep);
  return [s, w, round6(s + tileStep), round6(w + tileStep)];
}

function round6(x: number): number {
  return Math.round(x * 1e6) / 1e6;
}

export function haversineMeters(
  aLat: number,
  aLng: number,
  bLat: number,
  bLng: number,
): number {
  const R = 6371000;
  const rad = (d: number) => (d * Math.PI) / 180;
  const dLat = rad(bLat - aLat);
  const dLng = rad(bLng - aLng);
  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(rad(aLat)) * Math.cos(rad(bLat)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)));
}

/** UTC gün anahtarı "YYYY-MM-DD". */
export function utcDay(ms: number): string {
  return new Date(ms).toISOString().slice(0, 10);
}

// ---------------------------------------------------------------------------
// Bayrak (DESIGN §7, lib/core/models/world.dart FlagSpec)
// ---------------------------------------------------------------------------

export const freePatterns = ["solid", "horizontal", "vertical", "diagonal"];
export const proPatterns = ["cross", "chevron", "stripes", "quarters"];
export const freeEmblems = ["none", "star", "crescent", "sun", "bolt", "crown", "shield", "wolf"];
export const proEmblems = ["eagle", "lion", "tree", "mountain", "wave", "fire", "anchor", "heart"];

export interface FlagSpec {
  pattern: string;
  colors: number[];
  emblem: string;
}

/** Geçerli bayrağı normalleştirip döndürür; geçersizse null. */
export function validateFlag(f: unknown, isPro: boolean): FlagSpec | null {
  if (typeof f !== "object" || f === null || Array.isArray(f)) return null;
  const m = f as Record<string, unknown>;
  const keys = Object.keys(m);
  if (keys.some((k) => !["pattern", "colors", "emblem"].includes(k))) return null;
  const { pattern, colors, emblem } = m;
  if (typeof pattern !== "string" || typeof emblem !== "string") return null;
  const patterns = isPro ? [...freePatterns, ...proPatterns] : freePatterns;
  const emblems = isPro ? [...freeEmblems, ...proEmblems] : freeEmblems;
  if (!patterns.includes(pattern) || !emblems.includes(emblem)) return null;
  if (!Array.isArray(colors) || colors.length !== 3) return null;
  if (!colors.every((c) => Number.isInteger(c) && c >= 0 && c <= 0xffffffff)) return null;
  return { pattern, colors: [...colors] as number[], emblem };
}
